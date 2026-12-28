// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.20;

import "./IFX.sol";

interface IERC20 {
    function balanceOf(address) external view returns (uint256);
}

interface IERC1271 {
    function isValidSignature(bytes32, bytes calldata) external view returns (bytes4);
}

/// Example only. Not audited.
contract FXSettler is IFXSettler {
    bytes32 constant LEG_TYPEHASH = keccak256("FXLeg(bytes3 currency,uint256 chainId,address token,uint8 decimals,bytes32 destination)");
    bytes32 constant INTENT_TYPEHASH = keccak256("FXIntent(address taker,FXLeg sell,FXLeg buy,uint256 sellAmount,uint256 minBuyAmount,address policy,bytes32 policyId,address attestor,uint48 reviewPeriod,uint48 deadline,uint256 nonce)FXLeg(bytes3 currency,uint256 chainId,address token,uint8 decimals,bytes32 destination)");
    bytes32 constant QUOTE_TYPEHASH = keccak256("FXQuote(bytes32 intentHash,address maker,bytes32 makerDestination,uint256 buyAmount,uint48 validUntil,uint48 settleBy,uint256 nonce)");
    bytes32 constant ACCEPT_TYPEHASH = keccak256("FXAcceptance(bytes32 quoteHash)");

    struct Trade {
        Status status;
        uint48 settleBy;
        uint48 reviewPeriod;
        address payer;       // sends the bank payment, receives the escrow
        address beneficiary; // receives the bank payment, funded the escrow
        address attestor;
        address token;
        uint256 amount;
        address release;     // where the escrow goes once the bank payment is confirmed
    }

    mapping(bytes32 => Trade) private trades;
    mapping(bytes32 => bool) public usedIntent;
    mapping(address => mapping(bytes32 => bool)) public cancelled;
    uint256 private lock = 1;

    modifier nonReentrant() {
        require(lock == 1, "reentrant");
        lock = 2;
        _;
        lock = 1;
    }

    function open(FXIntent calldata i, FXQuote calldata q, bytes calldata makerSig, bytes calldata takerSig)
        external nonReentrant returns (bytes32 tradeId)
    {
        bytes32 intentHash = hashIntent(i);
        tradeId = hashQuote(q);
        require(q.intentHash == intentHash, "wrong intent");
        require(!usedIntent[intentHash], "intent used");
        require(!cancelled[q.maker][tradeId], "quote cancelled");
        require(block.timestamp <= i.deadline && block.timestamp <= q.validUntil, "expired");
        require(q.buyAmount >= i.minBuyAmount, "below minimum");
        require(_isSigner(q.maker, _digest(tradeId), makerSig), "maker signature");
        if (msg.sender != i.taker) {
            bytes32 accept = keccak256(abi.encode(ACCEPT_TYPEHASH, tradeId));
            require(_isSigner(i.taker, _digest(accept), takerSig), "taker signature");
        }
        if (i.policy != address(0)) {
            require(IFXPolicy(i.policy).isEligible(i.policyId, i.taker), "taker not eligible");
            require(IFXPolicy(i.policy).isEligible(i.policyId, q.maker), "maker not eligible");
        }

        bool sellToken = _isToken(i.sell);
        bool buyToken = _isToken(i.buy);
        require(sellToken || buyToken, "no token leg");
        usedIntent[intentHash] = true;
        emit FXOpened(tradeId, i.taker, q.maker, i, q);

        if (sellToken && buyToken) {
            trades[tradeId].status = Status.Settled;
            _pull(i.sell.token, i.taker, _addr(q.makerDestination), i.sellAmount);
            _pull(i.buy.token, q.maker, _addr(i.buy.destination), q.buyAmount);
            emit FXSettled(tradeId);
            return tradeId;
        }

        require(i.attestor != address(0) && i.attestor != i.taker && i.attestor != q.maker, "attestor");
        require(q.settleBy > block.timestamp, "settleBy");
        Trade storage t = trades[tradeId];
        t.status = Status.Open;
        t.settleBy = q.settleBy;
        t.reviewPeriod = i.reviewPeriod;
        t.attestor = i.attestor;
        if (sellToken) {
            // taker escrows tokens, maker pays the bank leg
            (t.payer, t.beneficiary) = (q.maker, i.taker);
            (t.token, t.amount) = (i.sell.token, i.sellAmount);
            t.release = _addr(q.makerDestination);
        } else {
            // maker escrows tokens, taker pays the bank leg
            (t.payer, t.beneficiary) = (i.taker, q.maker);
            (t.token, t.amount) = (i.buy.token, q.buyAmount);
            t.release = _addr(i.buy.destination);
        }
        _pull(t.token, t.beneficiary, address(this), t.amount);
    }

    function reportPayment(bytes32 id, bytes32 paymentReference) external {
        Trade storage t = trades[id];
        require(t.status == Status.Open && msg.sender == t.payer, "not payer");
        require(block.timestamp <= t.settleBy, "too late");
        t.status = Status.Reported;
        emit FXReported(id, paymentReference);
    }

    function confirmPayment(bytes32 id) external nonReentrant {
        Trade storage t = trades[id];
        require(t.status == Status.Open || t.status == Status.Reported, "not open");
        require(msg.sender == t.beneficiary || msg.sender == t.attestor, "not confirmer");
        t.status = Status.Settled;
        _send(t.token, t.release, t.amount);
        emit FXSettled(id);
    }

    function refund(bytes32 id) external nonReentrant {
        Trade storage t = trades[id];
        uint256 end = t.settleBy;
        if (t.status == Status.Reported) end += t.reviewPeriod;
        else require(t.status == Status.Open, "not open");
        require(block.timestamp > end || msg.sender == t.payer, "too early");
        t.status = Status.Refunded;
        _send(t.token, t.beneficiary, t.amount);
        emit FXRefunded(id);
    }

    function cancelQuote(FXQuote calldata q) external {
        require(msg.sender == q.maker, "not maker");
        bytes32 h = hashQuote(q);
        cancelled[q.maker][h] = true;
        emit FXQuoteCancelled(q.maker, h);
    }

    function status(bytes32 id) external view returns (Status) { return trades[id].status; }

    function hashIntent(FXIntent calldata i) public pure returns (bytes32) {
        return keccak256(bytes.concat(
            abi.encode(INTENT_TYPEHASH, i.taker, _hashLeg(i.sell), _hashLeg(i.buy), i.sellAmount, i.minBuyAmount),
            abi.encode(i.policy, i.policyId, i.attestor, i.reviewPeriod, i.deadline, i.nonce)
        ));
    }

    function hashQuote(FXQuote calldata q) public pure returns (bytes32) {
        return keccak256(abi.encode(QUOTE_TYPEHASH, q.intentHash, q.maker, q.makerDestination, q.buyAmount, q.validUntil, q.settleBy, q.nonce));
    }

    function domainSeparator() public view returns (bytes32) {
        return keccak256(abi.encode(
            keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
            keccak256("FXIntent"), keccak256("1"), block.chainid, address(this)
        ));
    }

    function _hashLeg(FXLeg calldata l) private pure returns (bytes32) {
        return keccak256(abi.encode(LEG_TYPEHASH, l.currency, l.chainId, l.token, l.decimals, l.destination));
    }

    function _digest(bytes32 h) private view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(), h));
    }

    function _isToken(FXLeg calldata l) private view returns (bool) {
        if (l.token == address(0)) {
            require(l.chainId == 0, "bank leg chain");
            return false;
        }
        require(l.chainId == block.chainid, "wrong chain");
        return true;
    }

    function _addr(bytes32 d) private pure returns (address a) {
        require(uint256(d) >> 160 == 0 && d != 0, "destination");
        a = address(uint160(uint256(d)));
    }

    function _isSigner(address who, bytes32 digest, bytes calldata sig) private view returns (bool) {
        if (who.code.length > 0) {
            try IERC1271(who).isValidSignature(digest, sig) returns (bytes4 v) { return v == 0x1626ba7e; } catch { return false; }
        }
        if (sig.length != 65) return false;
        bytes32 r = bytes32(sig[0:32]);
        bytes32 s = bytes32(sig[32:64]);
        if (uint256(s) > 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0) return false;
        address got = ecrecover(digest, uint8(sig[64]), r, s);
        return got != address(0) && got == who;
    }

    function _pull(address token, address from, address to, uint256 amount) private {
        uint256 before = IERC20(token).balanceOf(to);
        _call(token, abi.encodeWithSignature("transferFrom(address,address,uint256)", from, to, amount));
        require(IERC20(token).balanceOf(to) - before == amount, "short transfer");
    }

    function _send(address token, address to, uint256 amount) private {
        _call(token, abi.encodeWithSignature("transfer(address,uint256)", to, amount));
    }

    function _call(address token, bytes memory data) private {
        (bool ok, bytes memory out) = token.call(data);
        require(ok && token.code.length > 0 && (out.length == 0 || abi.decode(out, (bool))), "transfer failed");
    }
}
