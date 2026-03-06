// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BaseBridgeAdapter} from "./BaseBridgeAdapter.sol";

/**
 * @title IWanBridge
 * @notice Interface for WanBridge cross-chain bridge
 */
interface IWanBridge {
    /**
     * @notice Initiates a cross-chain token transfer by locking original tokens
     * @param smgId ID of the storeman group handling the transfer
     * @param tokenPairId ID of the token pair for cross-chain transfer
     * @param value Amount of tokens to transfer
     * @param userAccount Account information for receiving tokens on the destination chain
     */
    function userLock(
        bytes32 smgId,
        uint tokenPairId,
        uint value,
        bytes calldata userAccount
    ) external payable;

    /**
     * @notice Initiates a cross-chain token transfer by burning WRC20 tokens
     * @param smgId ID of the storeman group handling the transfer
     * @param tokenPairId ID of the token pair for cross-chain transfer
     * @param value Amount of tokens to transfer
     * @param fee Fee for the transfer operation
     * @param tokenAccount Address of the token contract
     * @param userAccount Account information for receiving tokens on the destination chain
     */
    function userBurn(
        bytes32 smgId,
        uint tokenPairId,
        uint value,
        uint fee,
        address tokenAccount,
        bytes calldata userAccount
    ) external payable;
}

/**
 * @title WanBridgeAdapter
 * @notice Adapter for WanBridge cross-chain bridge
 * @dev Supports both ERC20 tokens and native coin transfers
 */
contract WanBridgeAdapter is BaseBridgeAdapter {
    using SafeERC20 for IERC20;

    // ============ Constants ============

    /// @notice Native coin placeholder address
    address public constant NATIVE_COIN = address(0);

    // ============ State Variables ============

    /// @notice WanBridge contract address
    address public immutable WAN_BRIDGE;

    // ============ Constructor ============

    /**
     * @notice Initialize WanBridgeAdapter
     * @param wanBridge_ WanBridge contract address
     */
    constructor(
        address wanBridge_
    ) BaseBridgeAdapter() {
        require(wanBridge_ != address(0), "WanBridgeAdapter: invalid wanBridge");
        
        WAN_BRIDGE = wanBridge_;
    }

    // ============ Internal Functions ============

    /**
     * @notice Execute WanBridge cross-chain transfer
     * @param token Token address to bridge (use NATIVE_COIN for native coin)
     * @param amount Amount to bridge
     * @param toAddress Recipient address on target chain (converted to userAccount)
     * @param data Encoded bridge parameters: (bytes32 smgId, uint tokenPairId, bool isBurn, uint fee)
     * @return success Whether bridge operation succeeded
     */
    function _bridge(
        address token,
        uint256 amount,
        uint256 /* toChainId */,
        address toAddress,
        bytes calldata data
    ) internal override returns (bool success) {
        // Decode WanBridge specific parameters from data
        (bytes32 smgId, uint tokenPairId, bool isBurn) = abi.decode(
            data,
            (bytes32, uint, bool)
        );

        // Convert toAddress to bytes for userAccount
        bytes memory userAccount = abi.encodePacked(toAddress);

        if (isBurn) {
            // userBurn mode: burn WRC20 tokens (no approval needed)
            IWanBridge(WAN_BRIDGE).userBurn{value: msg.value}(
                smgId,
                tokenPairId,
                amount,
                0,
                token,
                userAccount
            );
        } else {
            // userLock mode: lock original tokens
            if (token == NATIVE_COIN) {
                // For native coin, call userLock with msg.value
                // msg.value already contains the amount to bridge + bridge fee sent by Vault
                IWanBridge(WAN_BRIDGE).userLock{value: msg.value}(
                    smgId,
                    tokenPairId,
                    amount,
                    userAccount
                );
            } else {
                // For ERC20 tokens, approve and call userLock
                IERC20(token).forceApprove(WAN_BRIDGE, amount);
                
                IWanBridge(WAN_BRIDGE).userLock{value: msg.value}(
                    smgId,
                    tokenPairId,
                    amount,
                    userAccount
                );
                
                // Reset approval to 0 for security
                IERC20(token).forceApprove(WAN_BRIDGE, 0);
            }
        }

        return true;
    }

    /**
     * @notice Receive function to accept native coin
     */
    receive() external payable {}
}
