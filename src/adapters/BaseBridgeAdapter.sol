// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IBridgeAdapter} from "../interfaces/IBridgeAdapter.sol";

/**
 * @title BaseBridgeAdapter
 * @notice Base implementation for cross-chain bridge adapters
 * @dev Provides common functionality and security checks for all bridge adapters
 */
abstract contract BaseBridgeAdapter is IBridgeAdapter, Ownable {
    using SafeERC20 for IERC20;

    // ============ State Variables ============

    /// @notice Whether adapter is enabled
    bool public enabled;

    // ============ Events ============

    event BridgeExecuted(address indexed token, uint256 amount, uint256 toChainId, address toAddress);
    event AdapterEnabled();
    event AdapterDisabled();

    // ============ Modifiers ============

    modifier whenEnabled() {
        require(enabled, "BaseBridgeAdapter: adapter is disabled");
        _;
    }

    // ============ Constructor ============

    constructor() {
        enabled = true;
    }

    // ============ External Functions ============

    /**
     * @notice Bridge assets to another chain
     * @param token Token address to bridge
     * @param amount Amount to bridge
     * @param toChainId Target chain ID
     * @param toAddress Recipient address on target chain
     * @param data Additional bridge-specific data
     * @return success Whether bridge operation succeeded
     * @dev msg.value should contain bridge fee in native token
     */
    function bridge(
        address token,
        uint256 amount,
        uint256 toChainId,
        address toAddress,
        bytes calldata data
    ) external payable virtual override whenEnabled returns (bool success) {
        require(amount > 0, "BaseBridgeAdapter: amount must be greater than 0");
        require(toAddress != address(0), "BaseBridgeAdapter: invalid recipient");

        if (token != address(0)) {
            // Transfer token from caller
            IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        }

        // Execute bridge logic (implemented by subclass)
        success = _bridge(token, amount, toChainId, toAddress, data);

        require(success, "BaseBridgeAdapter: bridge failed");

        emit BridgeExecuted(token, amount, toChainId, toAddress);
    }

    // ============ Admin Functions ============

    /**
     * @notice Enable adapter
     */
    function enable() external onlyOwner {
        enabled = true;
        emit AdapterEnabled();
    }

    /**
     * @notice Disable adapter
     */
    function disable() external onlyOwner {
        enabled = false;
        emit AdapterDisabled();
    }

    /**
     * @notice Emergency withdraw tokens
     * @param token Token address
     * @param to Recipient address
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address token, address to, uint256 amount) external onlyOwner {
        require(to != address(0), "BaseBridgeAdapter: invalid recipient");

        if (token == address(0)) {
            (bool sent, ) = payable(to).call{value: amount}("");
            require(sent, "BaseBridgeAdapter: native transfer failed");
        } else {
            IERC20(token).safeTransfer(to, amount);
        }
    }

    // ============ Internal Functions (Subclass Implementation) ============

    /**
     * @notice Execute bridge logic (implemented by subclass)
     * @param token Token address to bridge
     * @param amount Amount to bridge
     * @param toChainId Target chain ID
     * @param toAddress Recipient address on target chain
     * @param data Additional bridge-specific data
     * @return success Whether bridge operation succeeded
     */
    function _bridge(
        address token,
        uint256 amount,
        uint256 toChainId,
        address toAddress,
        bytes calldata data
    ) internal virtual returns (bool success);
}
