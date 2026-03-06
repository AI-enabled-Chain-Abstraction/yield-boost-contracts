// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IAdapter} from "../interfaces/IAdapter.sol";

/**
 * @title BaseAdapter
 * @notice Base adapter class providing common functionality and security checks
 * @dev All concrete adapters should inherit this contract
 */
abstract contract BaseAdapter is IAdapter, Ownable {
    using SafeERC20 for IERC20;

    // ============ State Variables ============

    /// @notice Managed asset address
    address private immutable _ASSET;

    /// @notice Whether adapter is enabled
    bool public enabled;

    // ============ Events ============

    event AdapterEnabled();
    event AdapterDisabled();
    event EmergencyWithdraw(address indexed token, uint256 amount);

    // ============ Modifiers ============

    modifier whenEnabled() {
        require(enabled, "BaseAdapter: adapter is disabled");
        _;
    }

    // ============ Constructor ============

    constructor(address asset_) {
        _ASSET = asset_;
        enabled = true;
    }

    // ============ External Functions ============

    /**
     * @notice Deposit assets into DeFi protocol
     * @param amount Amount to deposit
     * @param data Additional operation data
     * @return success Whether operation succeeded
     * @dev msg.value should contain native token if depositing native coin
     */
    function deposit(uint256 amount, bytes calldata data) 
        external 
        payable
        virtual 
        override 
        whenEnabled 
        returns (bool success) 
    {
        require(amount > 0, "BaseAdapter: amount must be greater than 0");
        
        // Transfer asset from caller
        if (_ASSET != address(0)) {
            IERC20(_ASSET).safeTransferFrom(msg.sender, address(this), amount);
        } else {
            require(msg.value >= amount, "BaseAdapter: insufficient msg.value");
        }

        // Execute deposit logic (implemented by subclass)
        success = _deposit(amount, data);

        require(success, "BaseAdapter: deposit failed");
    }

    /**
     * @notice Withdraw assets from DeFi protocol
     * @param amount Amount to withdraw
     * @param data Additional operation data
     * @return success Whether operation succeeded
     */
    function withdraw(uint256 amount, bytes calldata data) 
        external 
        virtual 
        override 
        whenEnabled 
        returns (bool success) 
    {
        require(amount > 0, "BaseAdapter: amount must be greater than 0");

        // Execute withdraw logic (implemented by subclass)
        success = _withdraw(amount, data);

        require(success, "BaseAdapter: withdraw failed");

        // Transfer assets back to caller
        if (_ASSET != address(0)) {
            uint256 balance = IERC20(_ASSET).balanceOf(address(this));
            if (balance > 0) {
                IERC20(_ASSET).safeTransfer(msg.sender, balance);
            }
        } else {
            uint256 balance = address(this).balance;
            if (balance > 0) {
                (bool sent, ) = payable(msg.sender).call{value: balance}("");
                require(sent, "BaseAdapter: native transfer failed");
            }
        }
    }

    /**
     * @notice Harvest yield
     * @return harvested Amount of base asset harvested
     */
    function harvest() 
        external 
        virtual 
        override 
        whenEnabled 
        returns (uint256 harvested) 
    {
        harvested = _harvest();
        
        if (harvested > 0) {
            // Transfer harvested assets back to caller
            if (_ASSET != address(0)) {
                IERC20(_ASSET).safeTransfer(msg.sender, harvested);
            } else {
                (bool sent, ) = payable(msg.sender).call{value: harvested}("");
                require(sent, "BaseAdapter: native transfer failed");
            }
        }
    }

    /**
     * @notice Query total value of current strategy
     * @return totalValue Total value in DeFi protocol
     */
    function getPosition(address _vault) 
        external 
        view 
        virtual 
        override 
        returns (uint256 totalValue) 
    {
        return _getPosition(_vault);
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
        require(to != address(0), "BaseAdapter: invalid recipient");

        if (token == address(0)) {
            (bool sent, ) = payable(to).call{value: amount}("");
            require(sent, "BaseAdapter: native transfer failed");
        } else {
            IERC20(token).safeTransfer(to, amount);
        }

        emit EmergencyWithdraw(token, amount);
    }

    // ============ View Functions ============

    /**
     * @notice Get asset address
     * @return Asset token address
     */
    function asset() external view override returns (address) {
        return _ASSET;
    }

    /**
     * @notice Get total assets managed by this adapter
     * @return total Total assets (principal + yield)
     */
    function totalAssets(address _vault) external view override returns (uint256) {
        return _getPosition(_vault);
    }

    /**
     * @notice Get receipt token address
     * @return receiptToken Receipt token address, address(0) if not applicable
     */
    function getReceiptToken() external view virtual override returns (address receiptToken) {
        return address(0);  // Default: no receipt token
    }

    // ============ Internal Functions (Subclass Implementation) ============

    /**
     * @notice Deposit assets into DeFi protocol (implemented by subclass)
     * @param amount Amount to deposit
     * @param data Operation data
     * @return success Whether succeeded
     */
    function _deposit(uint256 amount, bytes calldata data) 
        internal 
        virtual 
        returns (bool success);

    /**
     * @notice Withdraw assets from DeFi protocol (implemented by subclass)
     * @param amount Amount to withdraw
     * @param data Operation data
     * @return success Whether succeeded
     */
    function _withdraw(uint256 amount, bytes calldata data) 
        internal 
        virtual 
        returns (bool success);

    /**
     * @notice Specific implementation of harvest
     * @return harvested Amount harvested
     */
    function _harvest() internal virtual returns (uint256 harvested);

    /**
     * @notice Specific implementation of position query
     * @return totalValue Total value
     */
    function _getPosition(address user) internal view virtual returns (uint256 totalValue);
}
