// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {Manager} from "../src/Manager.sol";
import {YBToken} from "../src/YBToken.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MessageTypes} from "../src/libraries/MessageTypes.sol";

// Mock XPort that records dispatched messages
contract MockXPort {
    struct DispatchedMessage {
        uint256 toChainId;
        address toAddress;
        uint256 gasLimit;
        bytes message;
    }

    DispatchedMessage[] public dispatched;

    function dispatchMessageV2(
        uint256 toChainId,
        address toAddress,
        uint256 gasLimit,
        bytes calldata message
    ) external payable returns (bytes32 messageId) {
        dispatched.push(DispatchedMessage(toChainId, toAddress, gasLimit, message));
        return keccak256(abi.encodePacked(toChainId, toAddress, gasLimit, message, block.timestamp));
    }

    function getDispatchedCount() external view returns (uint256) {
        return dispatched.length;
    }

    function getDispatched(uint256 index) external view returns (DispatchedMessage memory) {
        return dispatched[index];
    }
}

/**
 * @title ManagerTest
 * @notice Unit tests for the Manager contract with ybToken model
 */
contract ManagerTest is Test {
    Manager public managerImpl;
    Manager public manager;
    MockXPort public xPort;

    address public owner = address(1);
    address public vault1 = address(2);
    address public vault2 = address(3);
    address public user = address(4);
    address public asset = address(5);

    uint256 public constant CHAIN_ID_1 = 42161; // Arbitrum
    uint256 public constant CHAIN_ID_2 = 10;    // Optimism

    bytes32 public assetId;
    YBToken public ybToken;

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

        manager.setGasLimit(2000000);

        // Register asset and create ybToken
        assetId = manager.registerAsset("USDT", 6);
        address ybTokenAddr = manager.createYBToken(assetId);
        ybToken = YBToken(ybTokenAddr);

        // Add Vaults
        manager.addVault(CHAIN_ID_1, vault1, asset, assetId);
        manager.addVault(CHAIN_ID_2, vault2, asset, assetId);

        vm.stopPrank();
    }

    // ============ Initialization Tests ============

    function testInitialize() public view {
        assertEq(manager.xPort(), address(xPort));
        assertEq(manager.gasLimit(), 2000000);
        assertEq(manager.owner(), owner);
    }

    function test_RevertWhen_InitializeZeroAddress() public {
        Manager newManager = new Manager();

        bytes memory initData = abi.encodeWithSelector(
            Manager.initialize.selector,
            address(0)
        );

        vm.expectRevert("Manager: invalid xPort");
        new ERC1967Proxy(address(newManager), initData);
    }

    // ============ YBToken Tests ============

    function testCreateYBToken() public view {
        assertEq(ybToken.name(), "Yield Boost USDT");
        assertEq(ybToken.symbol(), "ybUSDT");
        assertEq(ybToken.decimals(), 6);
        assertEq(ybToken.manager(), address(manager));
    }

    function test_RevertWhen_CreateYBTokenTwice() public {
        vm.prank(owner);
        vm.expectRevert("Manager: ybToken already exists");
        manager.createYBToken(assetId);
    }

    // ============ Vault Management Tests ============

    function testAddVault() public {
        uint256 chainId = 1;
        address newVault = address(0x123);

        vm.prank(owner);
        manager.addVault(chainId, newVault, asset, assetId);

        assertTrue(manager.approvedVaults(chainId, newVault));
        assertEq(manager.vaultAssetMapping(chainId, newVault), asset);
        assertEq(manager.getVaultListLength(), 3); // 2 from setUp + 1
    }

    function testRemoveVault() public {
        vm.prank(owner);
        manager.removeVault(CHAIN_ID_1, vault1);

        assertFalse(manager.approvedVaults(CHAIN_ID_1, vault1));
        assertEq(manager.getVaultListLength(), 1);
    }

    function test_RevertWhen_AddVaultZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert();
        manager.addVault(CHAIN_ID_1, address(0), asset, assetId);
    }

    function test_RevertWhen_AddVaultAlreadyApproved() public {
        vm.prank(owner);
        vm.expectRevert();
        manager.addVault(CHAIN_ID_1, vault1, asset, assetId);
    }

    function test_RevertWhen_RemoveVaultNotApproved() public {
        vm.prank(owner);
        vm.expectRevert("Manager: vault not approved");
        manager.removeVault(CHAIN_ID_1, address(0x999));
    }

    // ============ Deposit Tests ============

    function testDeposit_FirstDeposit_1to1() public {
        uint256 depositAmount = 1000e6;

        bytes memory message = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(message, bytes32(0), CHAIN_ID_1, vault1);

        // 1:1 for first deposit (wait, inflation mitigation burns 1000)
        // so user gets depositAmount - 1000
        assertEq(ybToken.balanceOf(user), depositAmount - 1000);
        assertEq(manager.getTotalUnderlyingAssets(assetId), depositAmount);
        assertEq(manager.vaultTrackedBalance(CHAIN_ID_1, vault1), depositAmount);
    }

    function testDeposit_SecondDeposit_AfterProfit() public {
        // First deposit: 1000e6
        uint256 deposit1 = 1000e6;
        bytes memory msg1 = MessageTypes.encodeDeposit(user, deposit1, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(msg1, bytes32(0), CHAIN_ID_1, vault1);

        // Report 100 profit → totalUnderlying = 1100, totalSupply = 1000
        bytes memory profitMsg = MessageTypes.encodeProfitReport(1100e6, 100e6, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg, bytes32(0), CHAIN_ID_1, vault1);

        // Second user deposits 1100 → should get 1000 ybTokens (1100 * 1000 / 1100)
        address user2 = address(0x20);
        bytes memory msg2 = MessageTypes.encodeDeposit(user2, 1100e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(msg2, bytes32(0), CHAIN_ID_1, vault1);

        assertEq(ybToken.balanceOf(user2), 1000e6);
        assertEq(manager.getTotalUnderlyingAssets(assetId), 2200e6);
    }

    function testDeposit_MultipleDeposits() public {
        uint256 deposit1 = 1000e6;
        uint256 deposit2 = 500e6;

        bytes memory msg1 = MessageTypes.encodeDeposit(user, deposit1, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(msg1, bytes32(0), CHAIN_ID_1, vault1);

        bytes memory msg2 = MessageTypes.encodeDeposit(user, deposit2, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(msg2, bytes32(0), CHAIN_ID_2, vault2);

        // 1000 burned from first deposit. First user gets 1000e6 - 1000. Second gets 500e6
        assertEq(ybToken.balanceOf(user), deposit1 - 1000 + deposit2);
        assertEq(manager.getTotalUnderlyingAssets(assetId), deposit1 + deposit2);
    }

    // ============ Profit Report Tests ============

    function testProfitReport_ExchangeRateIncreases() public {
        // Deposit 1000
        uint256 depositAmount = 1000e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        // Exchange rate before profit: 1e18 (1:1)
        uint256 rateBefore = manager.getExchangeRate(assetId);
        assertEq(rateBefore, 1e18);

        // Report 100 profit
        bytes memory profitMsg = MessageTypes.encodeProfitReport(1100e6, 100e6, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg, bytes32(0), CHAIN_ID_1, vault1);

        // Exchange rate after: 1100/1000 * 1e18 = 1.1e18
        uint256 rateAfter = manager.getExchangeRate(assetId);
        assertEq(rateAfter, 1.1e18);

        // User's underlying balance should be close to 1100
        // Total supply = 1000e6, total underlying = 1100e6
        // User balance = 1000e6 - 1000. Underling = (1000e6 - 1000) * 1100e6 / 1000e6
        uint256 expectedUnderlying = ((depositAmount - 1000) * 1100e6) / 1000e6;
        assertEq(manager.getUserUnderlyingBalance(user, assetId), expectedUnderlying);
    }

    function testProfitReport_VaultStateUpdated() public {
        uint256 depositAmount = 1000e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        uint256 totalAssets = 1100e6;
        uint256 profit = 100e6;
        bytes memory profitMsg = MessageTypes.encodeProfitReport(totalAssets, profit, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg, bytes32(0), CHAIN_ID_1, vault1);

        assertEq(manager.getVaultAssets(CHAIN_ID_1, vault1), totalAssets);
        assertEq(manager.getVaultCumulativeProfit(CHAIN_ID_1, vault1), profit);
    }

    // ============ Withdrawal Tests ============

    function testWithdraw_SpecificChain() public {
        // Deposit 1000 to vault1
        uint256 depositAmount = 1000e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        uint256 dispatchedBefore = xPort.getDispatchedCount();

        // User withdraws 500 ybTokens from chain 1
        vm.prank(user);
        manager.withdraw(assetId, 500e6, CHAIN_ID_1);

        // ybToken balance should decrease
        assertEq(ybToken.balanceOf(user), 500e6 - 1000);
        assertEq(manager.getTotalUnderlyingAssets(assetId), 500e6);

        // Should have dispatched one new WITHDRAW message
        assertEq(xPort.getDispatchedCount(), dispatchedBefore + 1);
    }

    function testWithdraw_WithProfit() public {
        // Deposit 1000
        uint256 depositAmount = 1000e6;
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        // Profit 100 → totalUnderlying = 1100
        bytes memory profitMsg = MessageTypes.encodeProfitReport(1100e6, 100e6, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg, bytes32(0), CHAIN_ID_1, vault1);

        // Withdraw all user's ybTokens
        uint256 bal = ybToken.balanceOf(user);
        vm.prank(user);
        manager.withdraw(assetId, bal, CHAIN_ID_1);

        assertEq(ybToken.balanceOf(user), 0);
        // Leftover total underlying is just the dead shares portion
        uint256 leftover = manager.getTotalUnderlyingAssets(assetId);
        assertEq(leftover, 1000 * 1100e6 / 1000e6);
    }

    function testWithdraw_AutoSelect() public {
        // Deposit 600 to vault1, 400 to vault2
        bytes memory msg1 = MessageTypes.encodeDeposit(user, 600e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(msg1, bytes32(0), CHAIN_ID_1, vault1);

        bytes memory msg2 = MessageTypes.encodeDeposit(user, 400e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(msg2, bytes32(0), CHAIN_ID_2, vault2);

        // Auto-select withdraw 800 (should take from vault1 first since it has more)
        vm.prank(user);
        manager.withdraw(assetId, 800e6, 0);

        assertEq(ybToken.balanceOf(user), 200e6 - 1000);
        // vault1 had 600, vault2 had 400. Greedy takes 600 from vault1, 200 from vault2
        assertEq(manager.vaultTrackedBalance(CHAIN_ID_1, vault1), 0);
        assertEq(manager.vaultTrackedBalance(CHAIN_ID_2, vault2), 200e6);
    }

    function test_RevertWhen_WithdrawZeroAmount() public {
        vm.prank(user);
        vm.expectRevert("Manager: amount must be greater than 0");
        manager.withdraw(assetId, 0, CHAIN_ID_1);
    }

    function test_RevertWhen_WithdrawInsufficientYbBalance() public {
        vm.prank(user);
        vm.expectRevert("Manager: insufficient ybToken balance");
        manager.withdraw(assetId, 1000e6, CHAIN_ID_1);
    }

    function test_RevertWhen_WithdrawInsufficientChainBalance() public {
        // Deposit 500 to vault1, 500 to vault2
        bytes memory depositMsg1 = MessageTypes.encodeDeposit(user, 500e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg1, bytes32(0), CHAIN_ID_1, vault1);

        bytes memory depositMsg2 = MessageTypes.encodeDeposit(user, 500e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg2, bytes32(0), CHAIN_ID_2, vault2);

        // Try to withdraw 600 from vault1 (which only has 500 tracked)
        vm.prank(user);
        vm.expectRevert("Manager: insufficient balance on target chain");
        manager.withdraw(assetId, 600e6, CHAIN_ID_1);
    }

    // ============ Withdraw Failed Tests ============

    function testWithdrawFailed_RefundsYbTokens() public {
        // Deposit 1000
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, 1000e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        // Withdraw 500
        vm.prank(user);
        manager.withdraw(assetId, 500e6, CHAIN_ID_1);
        assertEq(ybToken.balanceOf(user), 500e6 - 1000);

        // Simulate WITHDRAW_FAILED from vault - refund 200 of the 500 ybTokens
        bytes memory failMsg = MessageTypes.encodeWithdrawFailed(user, 200e6, 200e6, "Insufficient vault liquidity", asset);
        vm.prank(address(xPort));
        manager.wmbReceive(failMsg, bytes32(0), CHAIN_ID_1, vault1);

        // User should have 500 - 1000 + 200 = 700 - 1000 ybTokens
        assertEq(ybToken.balanceOf(user), 700e6 - 1000);
        // Total underlying should be restored
        assertEq(manager.getTotalUnderlyingAssets(assetId), 700e6);
    }

    // ============ Exchange Rate Tests ============

    function testExchangeRate_BeforeDeposit() public view {
        // Should be 1:1 before any deposits
        assertEq(manager.getExchangeRate(assetId), 1e18);
    }

    function testExchangeRate_AfterDeposit() public {
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, 1000e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        assertEq(manager.getExchangeRate(assetId), 1e18);
    }

    function testExchangeRate_AfterMultipleProfits() public {
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, 1000e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        // 10% profit
        bytes memory profitMsg1 = MessageTypes.encodeProfitReport(1100e6, 100e6, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg1, bytes32(0), CHAIN_ID_1, vault1);

        // Another 10% profit on 1100 → 110 profit
        bytes memory profitMsg2 = MessageTypes.encodeProfitReport(1210e6, 110e6, 0, 1 days);
        vm.prank(address(xPort));
        manager.wmbReceive(profitMsg2, bytes32(0), CHAIN_ID_1, vault1);

        // Rate: 1210/1000 = 1.21
        assertEq(manager.getExchangeRate(assetId), 1.21e18);
    }

    // ============ Access Control Tests ============

    function test_RevertWhen_WmbReceiveNotFromXPort() public {
        vm.prank(user);
        vm.expectRevert("Manager: caller is not XPort");
        manager.wmbReceive("", bytes32(0), CHAIN_ID_1, vault1);
    }

    function test_RevertWhen_WmbReceiveInvalidVault() public {
        bytes memory message = MessageTypes.encodeDeposit(user, 1000, asset);
        vm.prank(address(xPort));
        vm.expectRevert("Manager: vault not approved");
        manager.wmbReceive(message, bytes32(0), CHAIN_ID_1, address(0x999));
    }

    // ============ Admin Tests ============

    function testSetGasLimit() public {
        vm.prank(owner);
        manager.setGasLimit(3000000);
        assertEq(manager.gasLimit(), 3000000);
    }

    function test_RevertWhen_SetGasLimitZero() public {
        vm.prank(owner);
        vm.expectRevert("Manager: invalid gas limit");
        manager.setGasLimit(0);
    }

    function testPauseUnpause() public {
        vm.startPrank(owner);
        manager.pause();
        assertTrue(manager.paused());
        manager.unpause();
        assertFalse(manager.paused());
        vm.stopPrank();
    }

    // ============ View Function Tests ============

    function testGetUserUnderlyingBalance() public {
        bytes memory depositMsg = MessageTypes.encodeDeposit(user, 1000e6, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        uint256 expected = 1000e6 - 1000;
        assertEq(manager.getUserUnderlyingBalance(user, assetId), expected);
    }

    function testGetVaultAssets() public {
        bytes memory message = MessageTypes.encodeProfitReport(1000e6, 0, 0, 0);
        vm.prank(address(xPort));
        manager.wmbReceive(message, bytes32(0), CHAIN_ID_1, vault1);

        assertEq(manager.getVaultAssets(CHAIN_ID_1, vault1), 1000e6);
    }

    function testGetVaultListLength() public view {
        assertEq(manager.getVaultListLength(), 2);
    }

    // ============ Fuzz Tests ============

    function testFuzz_DepositAndWithdraw(uint256 depositAmount) public {
        // Bound to reasonable range
        depositAmount = bound(depositAmount, 1001, 1e18);

        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        uint256 ybBalance = ybToken.balanceOf(user);
        assertEq(ybBalance, depositAmount - 1000); // 1:1 for first deposit, 1000 burned

        // Withdraw all
        vm.prank(user);
        manager.withdraw(assetId, ybBalance, CHAIN_ID_1);

        assertEq(ybToken.balanceOf(user), 0);
        // Total underlying is just 1000 dead shares
        assertEq(manager.getTotalUnderlyingAssets(assetId), 1000);
    }

    function testFuzz_ExchangeRate(uint256 depositAmount, uint256 profit) public {
        depositAmount = bound(depositAmount, 1e6, 1e18);
        profit = bound(profit, 0, depositAmount); // profit can't exceed deposit for safety

        bytes memory depositMsg = MessageTypes.encodeDeposit(user, depositAmount, asset);
        vm.prank(address(xPort));
        manager.wmbReceive(depositMsg, bytes32(0), CHAIN_ID_1, vault1);

        if (profit > 0) {
            bytes memory profitMsg = MessageTypes.encodeProfitReport(
                depositAmount + profit, profit, 0, 1 days
            );
            vm.prank(address(xPort));
            manager.wmbReceive(profitMsg, bytes32(0), CHAIN_ID_1, vault1);
        }

        uint256 rate = manager.getExchangeRate(assetId);
        uint256 expectedRate = ((depositAmount + profit) * 1e18) / depositAmount;
        assertEq(rate, expectedRate);
    }
}
