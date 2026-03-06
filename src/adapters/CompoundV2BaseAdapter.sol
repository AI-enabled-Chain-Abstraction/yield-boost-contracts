// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BaseAdapter} from "./BaseAdapter.sol";

/**
 * @title ICToken
 * @notice Compound v2 CToken interface
 */
interface ICToken {
    function mint(uint256 mintAmount) external returns (uint256);
    function redeem(uint256 redeemTokens) external returns (uint256);
    function redeemUnderlying(uint256 redeemAmount) external returns (uint256);
    function balanceOf(address owner) external view returns (uint256);
    function balanceOfUnderlying(address owner) external returns (uint256);
    function exchangeRateCurrent() external returns (uint256);
    function exchangeRateStored() external view returns (uint256);
}

/**
 * @title CompoundV2BaseAdapter
 * @notice Shared base adapter for Compound v2 fork protocols (WanLend, BENQ, etc.)
 * @dev Deposits funds into Compound v2 fork to earn yield, ensures funds can only flow back to Vault
 */
abstract contract CompoundV2BaseAdapter is BaseAdapter {
    using SafeERC20 for IERC20;

    // ============ Constants ============

    uint256 private constant NO_ERROR = 0;

    // ============ State Variables ============

    /// @notice CToken address (yield-bearing token)
    address internal immutable _C_TOKEN;

    // ============ Events ============

    event Minted(uint256 amount, uint256 cTokensMinted);
    event Redeemed(uint256 underlyingAmount);

    // ============ Constructor ============

    constructor(address asset_, address cToken_) BaseAdapter(asset_) {
        require(cToken_ != address(0), "CompoundV2BaseAdapter: invalid cToken");
        _C_TOKEN = cToken_;
    }

    // ============ Internal Function Implementation ============

    /**
     * @notice Deposit assets into Compound v2 fork
     * @param amount Deposit amount
     * @dev Mints cTokens to this adapter, then transfers them to msg.sender (Vault)
     */
    function _deposit(uint256 amount, bytes calldata /*data*/)
        internal
        override
        returns (bool success)
    {
        uint256 initialCTokenBalance = ICToken(_C_TOKEN).balanceOf(address(this));

        IERC20(this.asset()).forceApprove(_C_TOKEN, amount);

        uint256 errorCode = ICToken(_C_TOKEN).mint(amount);
        require(errorCode == NO_ERROR, "CompoundV2BaseAdapter: mint failed");

        IERC20(this.asset()).forceApprove(_C_TOKEN, 0);

        uint256 cTokensMinted = ICToken(_C_TOKEN).balanceOf(address(this)) - initialCTokenBalance;
        IERC20(_C_TOKEN).safeTransfer(msg.sender, cTokensMinted);

        emit Minted(amount, cTokensMinted);
        return true;
    }

    /**
     * @notice Withdraw assets from Compound v2 fork
     * @param amount Withdrawal amount in underlying asset
     * @dev Uses redeemUnderlying for precise underlying amount, returns excess cTokens
     */
    function _withdraw(uint256 amount, bytes calldata /*data*/)
        internal
        override
        returns (bool success)
    {
        // Calculate cTokens needed (round up to ensure sufficient coverage)
        uint256 exchangeRate = ICToken(_C_TOKEN).exchangeRateCurrent();
        uint256 cTokensNeeded = (amount * 1e18 + exchangeRate - 1) / exchangeRate;

        // Transfer cTokens from caller to adapter
        IERC20(_C_TOKEN).safeTransferFrom(msg.sender, address(this), cTokensNeeded);

        // Use redeemUnderlying for precise underlying amount
        uint256 errorCode = ICToken(_C_TOKEN).redeemUnderlying(amount);
        require(errorCode == NO_ERROR, "CompoundV2BaseAdapter: redeem failed");

        // Return any excess cTokens to caller
        uint256 remainingCTokens = ICToken(_C_TOKEN).balanceOf(address(this));
        if (remainingCTokens > 0) {
            IERC20(_C_TOKEN).safeTransfer(msg.sender, remainingCTokens);
        }

        emit Redeemed(amount);
        return true;
    }

    /**
     * @notice Harvest yield (Compound v2 auto-compounds via exchange rate increase)
     */
    function _harvest() internal override pure returns (uint256 harvested) {
        return 0;
    }

    /**
     * @notice Query total underlying value for a given user
     * @param user Address to query (typically the Vault)
     * @return totalValue Total underlying asset value (cToken balance * exchange rate)
     */
    function _getPosition(address user) internal view override returns (uint256 totalValue) {
        uint256 cTokenBalance = ICToken(_C_TOKEN).balanceOf(user);
        if (cTokenBalance == 0) return 0;

        uint256 exchangeRate = ICToken(_C_TOKEN).exchangeRateStored();
        return (cTokenBalance * exchangeRate) / 1e18;
    }

    // ============ View Functions ============

    function cToken() external view returns (address) {
        return _C_TOKEN;
    }

    function getCTokenBalance(address account) external view returns (uint256) {
        return ICToken(_C_TOKEN).balanceOf(account);
    }

    function getUnderlyingBalance(address account) external returns (uint256) {
        return ICToken(_C_TOKEN).balanceOfUnderlying(account);
    }

    function getExchangeRate() external returns (uint256) {
        return ICToken(_C_TOKEN).exchangeRateCurrent();
    }

    function getStoredExchangeRate() external view returns (uint256) {
        return ICToken(_C_TOKEN).exchangeRateStored();
    }

    function getReceiptToken() external view override returns (address receiptToken) {
        return _C_TOKEN;
    }
}
