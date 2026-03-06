// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

/**
 * @title IXPort
 * @notice Wanchain XPort cross-chain bridge interface
 * @dev Used for cross-chain message passing between Manager and Vault
 */
interface IXPort {
    /**
     * @notice Send cross-chain message
     * @param toChainId Target chain ID
     * @param to Target contract address
     * @param gasLimit Gas limit for execution on target chain
     * @param data Message content
     * @return messageId Unique message identifier
     */
    function dispatchMessageV2(uint256 toChainId, address to, uint256 gasLimit, bytes calldata data) external returns (bytes32 messageId);
}
