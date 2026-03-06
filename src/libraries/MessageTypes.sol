// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

/**
 * @title MessageTypes
 * @notice Define cross-chain message types and data structures
 */
library MessageTypes {
    // Message type enumeration
    enum MessageType {
        DEPOSIT,           // Deposit message (Vault → Manager)
        WITHDRAW,          // Withdrawal message (Manager → Vault)
        WITHDRAW_FAILED,   // Withdrawal failed message (Vault → Manager)
        PROFIT_REPORT,     // Profit report (Vault → Manager)
        BRIDGE_NOTIFY,     // Bridge notification (Vault → Vault)
        SYNC_BALANCE       // Balance sync notification (Vault → Manager)
    }

    // Deposit message
    struct DepositMessage {
        address user;
        uint256 amount;
        address asset;
        uint256 timestamp;
    }

    // Withdrawal message (Manager → Vault)
    struct WithdrawMessage {
        address user;
        uint256 amount;
        uint256 ybRefundAmount;  // echoed back in WITHDRAW_FAILED for exact refund
        uint256 timestamp;
    }

    // Withdrawal failed message (Vault → Manager)
    struct WithdrawFailedMessage {
        address user;
        uint256 ybRefundAmount;
        uint256 failedAmount;
        string reason;
        address asset;           // fixed: exact asset refund
        uint256 timestamp;
    }

    // Profit report message
    struct ProfitReportMessage {
        uint256 totalAssets;  // Vault total net asset value (NAV)
        uint256 profit;       // Profit since last report
        uint256 loss;         // Loss since last report
        uint256 duration;     // Time duration since last report (seconds)
        uint256 timestamp;
    }

    // Bridge notification message (sent from source vault to target vault)
    struct BridgeNotifyMessage {
        bytes32 bridgeId;       // Unique bridge operation ID
        uint256 fromChainId;    // Source chain ID
        uint256 sentAmount;     // amount sent (before fees)
        uint256 expectedAmount; // Expected amount to receive (after fees)
        address asset;          // Asset address
        uint256 timestamp;
    }

    // Sync balance message for routing accurately
    struct SyncBalanceMessage {
        bool isIncrease;        // true for bridge in, false for bridge out
        uint256 amount;         // Amount to adjust
        address asset;          // Asset address
        uint256 timestamp;
    }

    /**
     * @notice Encode deposit message
     */
    function encodeDeposit(
        address user,
        uint256 amount,
        address asset
    ) internal view returns (bytes memory) {
        return abi.encode(
            MessageType.DEPOSIT,
            DepositMessage({
                user: user,
                amount: amount,
                asset: asset,
                timestamp: block.timestamp
            })
        );
    }

    /**
     * @notice Encode withdrawal message (Manager → Vault)
     */
    function encodeWithdraw(
        address user,
        uint256 amount,
        uint256 ybRefundAmount
    ) internal view returns (bytes memory) {
        return abi.encode(
            MessageType.WITHDRAW,
            WithdrawMessage({
                user: user,
                amount: amount,
                ybRefundAmount: ybRefundAmount,
                timestamp: block.timestamp
            })
        );
    }

    /**
     * @notice Encode withdrawal failed message (Vault → Manager)
     */
    function encodeWithdrawFailed(
        address user,
        uint256 ybRefundAmount,
        uint256 failedAmount,
        string memory reason,
        address asset
    ) internal view returns (bytes memory) {
        return abi.encode(
            MessageType.WITHDRAW_FAILED,
            WithdrawFailedMessage({
                user: user,
                ybRefundAmount: ybRefundAmount,
                failedAmount: failedAmount,
                reason: reason,
                asset: asset,
                timestamp: block.timestamp
            })
        );
    }

    /**
     * @notice Encode profit report message
     */
    function encodeProfitReport(
        uint256 totalAssets,
        uint256 profit,
        uint256 loss,
        uint256 duration
    ) internal view returns (bytes memory) {
        return abi.encode(
            MessageType.PROFIT_REPORT,
            ProfitReportMessage({
                totalAssets: totalAssets,
                profit: profit,
                loss: loss,
                duration: duration,
                timestamp: block.timestamp
            })
        );
    }

    /**
     * @notice Encode bridge notification message
     */
    function encodeBridgeNotify(
        bytes32 bridgeId,
        uint256 fromChainId,
        uint256 sentAmount,
        uint256 expectedAmount,
        address asset
    ) internal view returns (bytes memory) {
        return abi.encode(
            MessageType.BRIDGE_NOTIFY,
            BridgeNotifyMessage({
                bridgeId: bridgeId,
                fromChainId: fromChainId,
                sentAmount: sentAmount,
                expectedAmount: expectedAmount,
                asset: asset,
                timestamp: block.timestamp
            })
        );
    }

    /**
     * @notice Encode sync balance message
     */
    function encodeSyncBalance(
        bool isIncrease,
        uint256 amount,
        address asset
    ) internal view returns (bytes memory) {
        return abi.encode(
            MessageType.SYNC_BALANCE,
            SyncBalanceMessage({
                isIncrease: isIncrease,
                amount: amount,
                asset: asset,
                timestamp: block.timestamp
            })
        );
    }
}
