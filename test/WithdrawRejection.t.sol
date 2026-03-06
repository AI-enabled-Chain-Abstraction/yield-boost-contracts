// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {Manager} from "../src/Manager.sol";
import {YBToken} from "../src/YBToken.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MessageTypes} from "../src/libraries/MessageTypes.sol";

contract MockXPort {
    event MessageDispatched(uint256 indexed targetChainId, address indexed to, uint256 gasLimit, bytes message);

    struct DispatchedMessage {
        uint256 toChainId;
        address toAddress;
        uint256 gasLimit;
        bytes message;
    }

    DispatchedMessage[] public dispatched;

    function dispatchMessageV2(
        uint256 targetChainId,
        address to,
        uint256 gasLimit,
        bytes calldata message
    ) external payable returns (bytes32 messageId) {
        dispatched.push(DispatchedMessage(targetChainId, to, gasLimit, message));
        emit MessageDispatched(targetChainId, to, gasLimit, message);
        return keccak256(abi.encodePacked(targetChainId, to, gasLimit, message, block.timestamp));
    }

    function getDispatchedCount() external view returns (uint256) {
        return dispatched.length;
    }
}

/**
 * @title WithdrawFailureTest
 * @notice Tests for withdrawal failure and ybToken refund scenarios
 */
contract WithdrawFailureTest is Test {
    Manager public managerImpl;
    Manager public manager;
    MockXPort public xPort;
    YBToken public ybToken;

    address owner = address(0x1);
    address vault = address(0x2);
    address user = address(0x3);
    address asset = address(0x4);

    uint256 constant VAULT_CHAIN_ID = 1;
    uint256 constant GAS_LIMIT = 500000;

    bytes32 assetId;

    function setUp() public {
        vm.startPrank(owner);

        xPort = new MockXPort();
        managerImpl = new Manager();

        bytes memory initData = abi.encodeWithSelector(
            Manager.initialize.selector,
            address(xPort)
        );

        ERC1967Proxy proxy = new ERC1967Proxy(address(managerImpl), initData);
        manager = Manager(payable(address(proxy)));

        manager.setGasLimit(GAS_LIMIT);

        assetId = manager.registerAsset("USDC", 6);
        address ybTokenAddr = manager.createYBToken(assetId);
        ybToken = YBToken(ybTokenAddr);

        manager.addVault(VAULT_CHAIN_ID, vault, asset, assetId);

        vm.stopPrank();
    }

    function testWithdraw_Success() public {
        // User deposits 100 tokens
        uint256 depositAmount = 100e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // User has 100 ybTokens (-1000 burned)
        assertEq(ybToken.balanceOf(user), depositAmount - 1000);

        // User withdraws 50 ybTokens
        vm.prank(user);
        manager.withdraw(assetId, 50e6, VAULT_CHAIN_ID);

        // ybToken balance reduced
        assertEq(ybToken.balanceOf(user), 50e6 - 1000);
        assertEq(manager.getTotalUnderlyingAssets(assetId), 50e6);

        // WITHDRAW message dispatched (at least 1 new message for withdraw)
        assertGt(xPort.getDispatchedCount(), 0);
    }

    function testWithdraw_InsufficientYbTokens() public {
        // User deposits 100 tokens
        uint256 depositAmount = 100e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // User tries to withdraw 200 ybTokens (more than balance)
        vm.prank(user);
        vm.expectRevert("Manager: insufficient ybToken balance");
        manager.withdraw(assetId, 200e6, VAULT_CHAIN_ID);

        // User balance unchanged
        assertEq(ybToken.balanceOf(user), depositAmount - 1000);
    }

    function testWithdrawFailed_RefundsYbTokens() public {
        // User deposits 100 tokens
        uint256 depositAmount = 100e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // User withdraws 50
        vm.prank(user);
        manager.withdraw(assetId, 50e6, VAULT_CHAIN_ID);
        assertEq(ybToken.balanceOf(user), 50e6 - 1000);

        // Vault reports partial failure: 20 failed out of 50
        bytes memory failMsg = MessageTypes.encodeWithdrawFailed(user, 20e6, 20e6, "Insufficient vault liquidity", asset);
        vm.prank(address(xPort));
        manager.wmbReceive(failMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // User gets 20 ybTokens refunded
        assertEq(ybToken.balanceOf(user), 70e6 - 1000);
        // Total underlying restored for failed amount
        assertEq(manager.getTotalUnderlyingAssets(assetId), 70e6);
    }

    function testWithdrawFailed_FullFailure() public {
        // User deposits 100 tokens
        uint256 depositAmount = 100e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        uint256 bal = ybToken.balanceOf(user);

        // User withdraws all
        vm.prank(user);
        manager.withdraw(assetId, bal, VAULT_CHAIN_ID);
        assertEq(ybToken.balanceOf(user), 0);

        // Vault reports total failure
        // Assuming bal was the requested underlying amount as well since rate was 1:1
        bytes memory failMsg = MessageTypes.encodeWithdrawFailed(user, bal, bal, "No liquidity", asset);
        vm.prank(address(xPort));
        manager.wmbReceive(failMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // User gets all ybTokens back
        assertEq(ybToken.balanceOf(user), bal);
        assertEq(manager.getTotalUnderlyingAssets(assetId), 100e6);
    }

    function testWithdraw_WithProfitExchangeRate() public {
        // Deposit 100
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, 100e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // Report 20% profit
        bytes memory profitMsg = MessageTypes.encodeProfitReport(120e6, 20e6, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg, bytes32(0), VAULT_CHAIN_ID, vault);

        // User has 100e6 - 1000 ybTokens. Total Supply is 100e6, total underlying is 120e6
        uint256 expectedUserUnderlying = ((100e6 - 1000) * 120e6) / 100e6;
        assertEq(manager.getUserUnderlyingBalance(user, assetId), expectedUserUnderlying);

        // Withdraw 50 ybTokens → should get 60 underlying (50 * 120 / 100)
        vm.prank(user);
        manager.withdraw(assetId, 50e6, VAULT_CHAIN_ID);

        assertEq(ybToken.balanceOf(user), 50e6 - 1000);
        assertEq(manager.getTotalUnderlyingAssets(assetId), 60e6);
        assertEq(manager.getUserUnderlyingBalance(user, assetId), expectedUserUnderlying - 60e6);
    }
}
