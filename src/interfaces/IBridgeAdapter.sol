// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

/**
 * @title IBridgeAdapter
 * @notice Standard interface for cross-chain bridge adapters
 * @dev Generic bridge adapter interface that can be used by any contract
 */
interface IBridgeAdapter {
    /**
     * @notice Bridge assets to another chain
     * @param token Token address to bridge
     * @param amount Amount to bridge
     * @param toChainId Target chain ID
     * @param toAddress Recipient address on target chain
     * @param data Additional bridge-specific data
     * @return success Whether bridge operation succeeded
     * @dev msg.value should contain bridge fee in native token
     * @dev Caller must approve adapter to spend tokens before calling
     */
    function bridge(
        address token,
        uint256 amount,
        uint256 toChainId,
        address toAddress,
        bytes calldata data
    ) external payable returns (bool success);
}
