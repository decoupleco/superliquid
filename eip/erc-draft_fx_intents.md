---
title: Foreign Exchange Intents
description: Signed currency quotes that can settle in tokens, through a bank, or one of each
author: <name (@github-username)>
discussions-to: <Ethereum Magicians thread URL>
status: Draft
type: Standards Track
category: ERC
created: 2026-12-28
requires: 20, 712, 1271
---

## Abstract

This ERC defines a common format for asking for, quoting and settling a currency exchange. A taker describes the two currencies, the amounts and who may quote. Makers answer with quotes signed under [ERC-712](./eip-712.md). The taker accepts one quote, and a settler contract carries it out. Each side of the exchange, called a leg, is either an [ERC-20](./eip-20.md) token or a payment to a bank account. When both legs are tokens, they move in one transaction. When one leg is a bank payment, the tokens are held until that payment is confirmed or the time limit passes.

## Motivation

Businesses exchange currencies through banks, payment companies and stablecoin venues. Each has its own quote format, so prices are hard to compare and each connection is built separately.

Existing intent formats describe token swaps. They do not say which currency a token represents, cannot express a payout to a bank account, and leave each application to decide how to limit trading to approved businesses.

A shared format lets one request reach several makers, lets a wallet show the user what they are signing, and lets a settler enforce the accepted price.

## Specification

The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in RFC 2119 and RFC 8174.

### Terms

- **Taker**: the party asking for the exchange.
- **Maker**: the party quoting a price.
- **Token leg**: a leg paid in an ERC-20 token.
- **Bank leg**: a leg paid outside the chain, to a bank or payment account.
- **Payer**: in a trade with a bank leg, the party that sends the bank payment.
- **Beneficiary**: in a trade with a bank leg, the party that receives the bank payment. The beneficiary's tokens are held by the settler.
- **Attestor**: a third party, named in the intent, that can confirm a bank payment.

### Data structures

```solidity
struct FXLeg {
    bytes3 currency;     // ISO 4217 code in ASCII, for example "EUR"
    uint256 chainId;     // chain of the token, or 0 for a bank leg
    address token;       // token contract, or address(0) for a bank leg
    uint8 decimals;      // decimals used by amounts of this leg
    bytes32 destination; // token leg: recipient address, left padded; bank leg: payout commitment
}

struct FXIntent {
    address taker;
    FXLeg sell;
    FXLeg buy;
    uint256 sellAmount;
    uint256 minBuyAmount;
    address policy;      // IFXPolicy contract, or address(0) for no restriction
    bytes32 policyId;
    address attestor;    // confirms bank payments; address(0) if both legs are tokens
    uint48 reviewPeriod; // seconds allowed to confirm a reported bank payment
    uint48 deadline;     // last time the intent can be opened
    uint256 nonce;
}

struct FXQuote {
    bytes32 intentHash;
    address maker;
    bytes32 makerDestination; // where the maker receives the sell leg
    uint256 buyAmount;
    uint48 validUntil;   // last time the quote can be opened
    uint48 settleBy;     // last time a bank payment can be reported
    uint256 nonce;
}
```

For a token leg:

- `token` MUST NOT be the zero address, and `chainId` MUST be the chain of the settler.
- `decimals` MUST equal the decimals of the token.
- `destination` MUST be the recipient's address, left padded to 32 bytes.

For a bank leg:

- `token` MUST be the zero address and `chainId` MUST be 0.
- `decimals` SHOULD be the number of minor unit digits that ISO 4217 gives for the currency.
- `destination` MUST be `keccak256(abi.encode(salt, payoutDetails))`, where `salt` is 32 random bytes and `payoutDetails` is the byte string agreed by the parties. The salt and details MUST be shared only with the parties that need them, and MUST NOT be published on chain.

`currency` states which currency a leg represents. For a token leg it is a claim made by the taker, not proof that the token holds its value.

`sell.destination` is not used for payment, because the maker chooses where to receive the sell leg through `makerDestination`. When the sell leg is a bank leg, `makerDestination` MUST be a payout commitment built as described above.

### Signatures

Signatures MUST follow ERC-712 with this domain:

- `name`: `"FXIntent"`
- `version`: `"1"`
- `chainId`: the chain of the settler
- `verifyingContract`: the settler

The maker signs `FXQuote`. The taker accepts by signing:

```
FXAcceptance(bytes32 quoteHash)
```

`quoteHash` is the ERC-712 struct hash of the quote. The quote contains the struct hash of the intent, so an acceptance covers every term of both.

An intent sent as a request for quotes does not need a signature. A price without a valid maker signature MUST be presented as indicative.

If a signer has contract code, the settler MUST verify the signature through [ERC-1271](./eip-1271.md).

### Eligibility

```solidity
interface IFXPolicy {
    function isEligible(bytes32 policyId, address account) external view returns (bool);
}
```

If `policy` is not the zero address, the settler MUST call `isEligible` for both the taker and the maker when the trade is opened, and MUST revert if either call returns false. Policy contracts MUST NOT expose personal information.

### Settler

A compliant settler MUST implement:

```solidity
interface IFXSettler {
    enum Status { None, Open, Reported, Settled, Refunded }

    event FXOpened(bytes32 indexed tradeId, address indexed taker, address indexed maker, FXIntent intent, FXQuote quote);
    event FXReported(bytes32 indexed tradeId, bytes32 paymentReference);
    event FXSettled(bytes32 indexed tradeId);
    event FXRefunded(bytes32 indexed tradeId);
    event FXQuoteCancelled(address indexed maker, bytes32 indexed quoteHash);

    function open(FXIntent calldata intent, FXQuote calldata quote, bytes calldata makerSignature, bytes calldata takerSignature) external returns (bytes32 tradeId);
    function reportPayment(bytes32 tradeId, bytes32 paymentReference) external;
    function confirmPayment(bytes32 tradeId) external;
    function refund(bytes32 tradeId) external;
    function cancelQuote(FXQuote calldata quote) external;
    function status(bytes32 tradeId) external view returns (Status);
    function hashIntent(FXIntent calldata intent) external view returns (bytes32);
    function hashQuote(FXQuote calldata quote) external view returns (bytes32);
}
```

#### `open`

The trade identifier MUST be the struct hash of the quote. `open` MUST revert if any of these is true:

- `quote.intentHash` is not the struct hash of `intent`.
- The intent has already been opened, or the maker has cancelled the quote.
- The current time is later than `intent.deadline` or `quote.validUntil`.
- `quote.buyAmount` is lower than `intent.minBuyAmount`.
- The maker's signature is not valid.
- The caller is not the taker and the taker's acceptance is not valid.
- A party is not eligible.
- Neither leg is a token leg.
- One leg is a bank leg, and `attestor` is the zero address, the taker or the maker.
- One leg is a bank leg, and `settleBy` is not in the future.

If both legs are token legs, `open` MUST transfer `sellAmount` to the maker's destination and `buyAmount` to the taker's destination in the same transaction, emit `FXOpened` and `FXSettled`, and set the status to `Settled`.

If one leg is a bank leg, `open` MUST transfer the token leg from the beneficiary to the settler, emit `FXOpened`, and set the status to `Open`.

A settler MUST revert if a recipient's balance does not increase by exactly the expected amount.

#### `reportPayment`

Only the payer MAY call this function, while the status is `Open` and no later than `settleBy`. It sets the status to `Reported`. `paymentReference` SHOULD be a salted hash of the bank reference.

#### `confirmPayment`

Only the beneficiary or the attestor MAY call this function, while the status is `Open` or `Reported`. It MUST send the held tokens to the payer's destination for that leg and set the status to `Settled`.

#### `refund`

`refund` returns the held tokens to the beneficiary and sets the status to `Refunded`. It MUST succeed only while the status is `Open` or `Reported`, and only if one of these is true:

- The caller is the payer.
- The status is `Open` and the time is later than `settleBy`.
- The status is `Reported` and the time is later than `settleBy + reviewPeriod`.

#### `cancelQuote`

Only the maker MAY cancel a quote. A cancelled quote MUST NOT be opened.

### Exchanges between two bank accounts

The same messages MAY be used to quote an exchange where both legs are bank legs. A settler MUST NOT open such a trade, because it holds nothing that could protect either party.

## Rationale

**A currency code on every leg.** Two tokens can represent the same currency, and a bank leg has no token at all. The ISO 4217 code lets quotes for euro tokens and euro bank payments be compared.

**The taker accepts a specific quote.** If the taker signed only the intent, a third party could settle at the lowest price the taker allowed, even when a better quote was available.

**An attestor instead of an oracle.** A contract cannot see a bank account. The draft names who is trusted for that fact, so both parties agree to it before signing. An attestor can be a payment company, a group of signers or a contract that checks a proof.

**A review period.** A bank payment can be sent just before the time limit. Reporting it delays the refund, so the attestor has time to check.

**Eligibility by reference.** The rules for who may trade differ by country and by provider. The settler asks a yes or no question and leaves the rules, and any personal data, elsewhere.

**Relation to cross-chain intents.** This ERC covers one settlement chain. A protocol could offer a resolver under [ERC-7683](./eip-7683.md) so that general solvers can read these orders.

## Backwards Compatibility

No backward compatibility issues found. Existing ERC-20 tokens work without changes, except tokens that charge a fee on transfer, which a settler rejects.

## Test Cases

The [test script](../assets/eip-draft_fx_intents/test.js) covers settlement for each type of leg, refunds, replay, cancellation, expiry, changed prices and eligibility.

## Reference Implementation

An unaudited example is in [FXSettler.sol](../assets/eip-draft_fx_intents/FXSettler.sol), with its interfaces in [IFX.sol](../assets/eip-draft_fx_intents/IFX.sol).

## Security Considerations

**Bank payments need trust.** The attestor can release held tokens without a payment. If the attestor stops responding, a payer who has already sent the money can lose both sides, because the beneficiary receives a refund after the review period. Parties should choose an attestor they can hold to account and a review period longer than the bank's processing time.

**Bank payments can be reversed.** Confirmation should wait until the payment is final under the rules of the payment system.

**Free options.** A signed quote lets the taker wait to see whether the market moves. Makers should keep `validUntil` short and can cancel quotes. A cancellation can lose a race with an opening transaction.

**Token value.** The currency code does not prove that a token is redeemable or holds its value. Wallets should show the token address and issuer as well as the currency.

**Private data.** Payout details and bank references can be guessed if they are hashed without a random salt. Trades and eligibility checks also link addresses to businesses that others may recognise.

**Policy contracts.** A policy contract can change its answer, refuse one party or run out of gas. Eligibility is checked when a trade opens, not when it settles. A token issuer can also freeze tokens held by the settler.

**Reentrancy.** Settlers call token, policy and signer contracts chosen by the parties. They should update status before transferring tokens and block reentrant calls.

## Copyright

Copyright and related rights waived via [CC0](../LICENSE.md).
