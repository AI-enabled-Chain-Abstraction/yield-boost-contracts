// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BaseAdapter} from "./BaseAdapter.sol";

/**
 * @title IComet
 * @notice Compound V3 (Comet) interface
 */
interface IComet {
    function supply(address asset, uint256 amount) external;
    function supplyTo(address dst, address asset, uint256 amount) external;
    function withdraw(address asset, uint256 amount) external;
    function withdrawTo(address to, address asset, uint256 amount) external;
    function withdrawFrom(address src, address to, address asset, uint256 amount) external;
    function balanceOf(address account) external view returns (uint256);
    function baseToken() external view returns (address);
    function accrueAccount(address account) external;
    function totalSupply() external view returns (uint256);
    function totalBorrow() external view returns (uint256);
}

/**
 * @title CompoundV3Adapter
 * @notice Compound V3 (Comet) protocol adapter
 */
contract CompoundV3Adapter is BaseAdapter {
    using SafeERC20 for IERC20;

    // ============ State Variables ============

    /// @notice Comet contract address
    address private immutable _COMET;

    // ============ Events ============

    event Supplied(uint256 amount);
    event Withdrawn(uint256 amount);

    // ============ Constructor ============

    constructor(
        address asset_,
        address comet_
    ) BaseAdapter(asset_) {
        require(comet_ != address(0), "CompoundV3Adapter: invalid comet");

        // Verify that the asset matches Comet's base token
        require(
            IComet(comet_).baseToken() == asset_,
            "CompoundV3Adapter: asset mismatch with comet base token"
        );

        _COMET = comet_;
    }

    // ============ Internal Function Implementation ============

    /**
     * @notice Deposit assets into Compound V3
     * @param amount Deposit amount
     */
    function _deposit(uint256 amount, bytes calldata /*data*/)
        internal
        override
        returns (bool success)
    {
        // Approve Comet to spend underlying asset
        IERC20(this.asset()).forceApprove(_COMET, amount);

        // Supply to Comet, balance credited to msg.sender (Vault)
        // Using supplyTo to explicitly specify the recipient
        IComet(_COMET).supplyTo(msg.sender, this.asset(), amount);

        // Reset approval to 0 for security
        IERC20(this.asset()).forceApprove(_COMET, 0);

        emit Supplied(amount);
        return true;
    }

    /**
     * @notice Withdraw assets from Compound V3
     * @param amount Withdrawal amount
     */
    function _withdraw(uint256 amount, bytes calldata /*data*/)
        internal
        override
        returns (bool success)
    {
        // Check caller has sufficient balance in Comet
        uint256 cometBalance = IComet(_COMET).balanceOf(msg.sender);
        require(cometBalance >= amount, "CompoundV3Adapter: insufficient balance");

        // Transfer Comet tokens (receipt tokens) from Vault to this adapter
        IERC20(_COMET).safeTransferFrom(msg.sender, address(this), amount);

        // Withdraw base tokens from Comet
        // The base asset will be transferred to this adapter
        IComet(_COMET).withdraw(this.asset(), amount);

        emit Withdrawn(amount);
        return true;
    }

    /**
     * @notice Harvest yield (Compound V3 auto-compounds)
     */
    function _harvest() internal override pure returns (uint256 harvested) {
        return 0;
    }

    /**
     * @notice Query adapter's total assets in Compound V3
     */
    function _getPosition(address user) internal view override returns (uint256 totalValue) {
        return IComet(_COMET).balanceOf(user);
    }

    // ============ View Functions ============

    /**
     * @notice Get Comet contract address
     */
    function comet() external view returns (address) {
        return _COMET;
    }

    /**
     * @notice Get base token address from Comet
     */
    function baseToken() external view returns (address) {
        return IComet(_COMET).baseToken();
    }

    /**
     * @notice Get supply balance for a given address in Comet
     */
    function getSupplyBalance(address account) external view returns (uint256) {
        return IComet(_COMET).balanceOf(account);
    }

    /**
     * @notice Get total supply in the Comet market
     */
    function getTotalSupply() external view returns (uint256) {
        return IComet(_COMET).totalSupply();
    }

    /**
     * @notice Get total borrow in the Comet market
     */
    function getTotalBorrow() external view returns (uint256) {
        return IComet(_COMET).totalBorrow();
    }

    /**
     * @notice Get receipt token (Comet itself) address
     */
    function getReceiptToken() external view override returns (address receiptToken) {
        return _COMET;
    }

    /**
     * @notice Accrue interest for a specific account
     */
    function accrueAccount(address account) external {
        IComet(_COMET).accrueAccount(account);
    }
}
