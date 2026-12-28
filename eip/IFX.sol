// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.20;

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

interface IFXPolicy {
    function isEligible(bytes32 policyId, address account) external view returns (bool);
}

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
