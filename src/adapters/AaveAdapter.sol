// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BaseAdapter} from "./BaseAdapter.sol";

/**
 * @title IAavePool
 * @notice Aave V3 Pool interface (simplified)
 */
interface IAavePool {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 referralCode) external;
    function withdraw(address asset, uint256 amount, address to) external returns (uint256);
}

/**
 * @title IAToken
 * @notice Aave aToken interface
 */
interface IAToken {
    function balanceOf(address account) external view returns (uint256);
}

/**
 * @title AaveAdapter
 * @notice Aave V3 protocol adapter
 * @dev Deposits funds into Aave to earn yield, ensures funds can only flow back to Vault
 */
contract AaveAdapter is BaseAdapter {
    using SafeERC20 for IERC20;

    // ============ State Variables ============

    /// @notice Aave Pool address
    address private immutable _AAVE_POOL;

    /// @notice aToken address (yield-bearing token)
    address private immutable _A_TOKEN;

    // ============ Events ============

    event Supplied(uint256 amount);
    event Withdrawn(uint256 amount);

    // ============ Constructor ============

    constructor(
        address asset_,
        address aavePool_,
        address aToken_
    ) BaseAdapter(asset_) {
        require(aavePool_ != address(0), "AaveAdapter: invalid aave pool");
        require(aToken_ != address(0), "AaveAdapter: invalid aToken");

        _AAVE_POOL = aavePool_;
        _A_TOKEN = aToken_;
    }

    // ============ Internal Function Implementation ============

    /**
     * @notice Deposit assets into Aave
     * @param amount Deposit amount
     */
    function _deposit(uint256 amount, bytes calldata /*data*/) 
        internal 
        override 
        returns (bool success) 
    {
        // Approve Aave Pool to spend asset
        IERC20(this.asset()).forceApprove(_AAVE_POOL, amount);

        // Supply to Aave, aToken goes directly to msg.sender (the caller)
        IAavePool(_AAVE_POOL).supply(this.asset(), amount, msg.sender, 0);

        // Reset approval to 0 for security
        IERC20(this.asset()).forceApprove(_AAVE_POOL, 0);

        emit Supplied(amount);
        return true;
    }

    /**
     * @notice Withdraw assets from Aave
     * @param amount Withdrawal amount (0 means all)
     */
    function _withdraw(uint256 amount, bytes calldata /*data*/) 
        internal 
        override 
        returns (bool success) 
    {
        // Transfer aToken from caller to adapter (caller has already approved)
        IERC20(_A_TOKEN).safeTransferFrom(msg.sender, address(this), amount);

        // Approve Aave Pool to burn aToken
        IERC20(_A_TOKEN).forceApprove(_AAVE_POOL, amount);

        // Withdraw from Aave, assets go to this adapter (will be transferred to caller by BaseAdapter)
        uint256 withdrawn = IAavePool(_AAVE_POOL).withdraw(this.asset(), amount, address(this));

        emit Withdrawn(withdrawn);
        return true;
    }

    /**
     * @notice Harvest yield (Aave auto-compounds, no additional operation needed)
     */
    function _harvest() internal override pure returns (uint256 harvested) {
        // Aave V3 automatically compounds yield into aToken balance
        // Return 0 here as yield is already reflected in aToken balance growth
        return 0;
    }

    /**
     * @notice Query adapter's total assets in Aave
     */
    function _getPosition(address user) internal view override returns (uint256 totalValue) {
        // Return amount of aToken held by this adapter (includes principal and yield)
        return IAToken(_A_TOKEN).balanceOf(user);
    }

    // ============ View Functions ============

    /**
     * @notice Get Aave Pool address
     * @return Aave Pool contract address
     */
    function aavePool() external view returns (address) {
        return _AAVE_POOL;
    }

    /**
     * @notice Get aToken address
     * @return aToken contract address
     */
    function aToken() external view returns (address) {
        return _A_TOKEN;
    }

    /**
     * @notice Get aToken balance for a given address
     * @param account Address to query
     * @return aToken balance
     */
    function getATokenBalance(address account) external view returns (uint256) {
        return IAToken(_A_TOKEN).balanceOf(account);
    }

    /**
     * @notice Get receipt token (aToken) address
     * @return receiptToken aToken address
     */
    function getReceiptToken() external view override returns (address receiptToken) {
        return _A_TOKEN;
    }
}
