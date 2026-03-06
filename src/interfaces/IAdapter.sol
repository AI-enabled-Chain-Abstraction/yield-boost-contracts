// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

/**
 * @title IAdapter
 * @notice Standard interface for strategy adapters
 * @dev Generic adapter interface that can be used by any contract
 */
interface IAdapter {
    /**
     * @notice Deposit assets into DeFi protocol
     * @param amount Amount to deposit
     * @param data Additional operation data (encoded parameters)
     * @return success Whether operation succeeded
     * @dev msg.value should contain native token if depositing native coin
     * @dev Caller must approve adapter to spend tokens before calling
     */
    function deposit(uint256 amount, bytes calldata data) external payable returns (bool success);

    /**
     * @notice Withdraw assets from DeFi protocol
     * @param amount Amount to withdraw
     * @param data Additional operation data (encoded parameters)
     * @return success Whether operation succeeded
     */
    function withdraw(uint256 amount, bytes calldata data) external returns (bool success);

    /**
     * @notice Harvest yield and convert to base asset
     * @return harvested Amount of base asset harvested
     */
    function harvest() external returns (uint256 harvested);

    /**
     * @notice Query total value of current strategy
     * @return totalValue Total value in DeFi protocol (principal + yield)
     */
    function getPosition(address _vault) external view returns (uint256 totalValue);

    /**
     * @notice Get asset address managed by adapter
     * @return Asset token address
     */
    function asset() external view returns (address);

    /**
     * @notice Get total assets managed by this adapter
     * @return total Total assets (principal + yield)
     */
    function totalAssets(address _vault) external view returns (uint256);

    /**
     * @notice Get receipt token address (e.g., aToken for Aave)
     * @return receiptToken Receipt token address, address(0) if not applicable
     */
    function getReceiptToken() external view returns (address receiptToken);
}
