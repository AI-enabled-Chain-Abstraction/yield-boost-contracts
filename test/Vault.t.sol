// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {Vault} from "../src/Vault.sol";
import {BaseAdapter} from "../src/adapters/BaseAdapter.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MessageTypes} from "../src/libraries/MessageTypes.sol";

// Mock ERC20 Token
contract MockERC20 is ERC20 {
    constructor() ERC20("Mock Token", "MOCK") {
        _mint(msg.sender, 1000000 * 10**18);
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

// Mock XPort
contract MockXPort {
    event MessageSent(uint256 toChainId, address toAddress, bytes message);

    function dispatchMessageV2(
        uint256 toChainId,
        address toAddress,
        uint256 gasLimit,
        bytes calldata message
    ) external payable returns (bytes32 messageId) {
        emit MessageSent(toChainId, toAddress, message);
        return keccak256(abi.encodePacked(toChainId, toAddress, gasLimit, message, block.timestamp));
    }
}

// Mock Adapter that tracks position without transferring tokens
// (Vault approves adapter, but adapter just pretends to deposit/withdraw)
contract MockAdapter is BaseAdapter {
    uint256 private _position;

    constructor(address asset_) BaseAdapter(asset_) {}

    function _deposit(uint256 amount, bytes calldata)
        internal
        override
        returns (bool)
    {
        _position += amount;
        return true;
    }

    function _withdraw(uint256 amount, bytes calldata)
        internal
        override
        returns (bool)
    {
        if (_position >= amount) {
            _position -= amount;
        }
        return true;
    }

    function _harvest() internal pure override returns (uint256) {
        return 0;
    }

    function _getPosition(address) internal view override returns (uint256) {
        return _position;
    }

    function setPosition(uint256 position) external {
        _position = position;
    }
}

contract VaultTest is Test {
    Vault public vaultImpl;
    Vault public vault;
    MockERC20 public token;
    MockXPort public xPort;
    MockAdapter public adapter;

    address public owner = address(1);
    address public agent = address(2);
    address public manager = address(3);
    address public user = address(4);

    uint256 public constant MANAGER_CHAIN_ID = 888;

    function setUp() public {
        vm.startPrank(owner);

        // Deploy mock contracts
        token = new MockERC20();
        xPort = new MockXPort();

        // Deploy Vault implementation
        vaultImpl = new Vault();

        // Prepare initialization data
        bytes memory initData = abi.encodeWithSelector(
            Vault.initialize.selector,
            owner,
            address(xPort),
            manager,
            MANAGER_CHAIN_ID,
            agent
        );

        // Deploy proxy contract
        ERC1967Proxy proxy = new ERC1967Proxy(address(vaultImpl), initData);
        vault = Vault(payable(address(proxy)));

        // Set asset
        vault.setAsset(address(token));

        // Deploy Mock Adapter
        adapter = new MockAdapter(address(token));

        // Add adapter to whitelist
        vault.addAdapter(address(adapter));

        // Mint tokens to user
        token.mint(user, 10000 * 10**18);

        vm.stopPrank();
    }

    // ============ Deposit Tests ============

    function testDeposit() public {
        uint256 depositAmount = 1000 * 10**18;

        vm.startPrank(user);
        token.approve(address(vault), depositAmount);

        vm.expectEmit(true, false, false, true);
        emit Vault.Deposited(user, depositAmount, block.timestamp);

        vault.deposit(depositAmount);
        assertEq(token.balanceOf(address(vault)), depositAmount);
        vm.stopPrank();
    }

    function testDepositFor() public {
        uint256 depositAmount = 1000 * 10**18;
        address recipient = address(0x99);

        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.depositFor(recipient, depositAmount);
        assertEq(token.balanceOf(address(vault)), depositAmount);
        vm.stopPrank();
    }

    // ============ Withdrawal via Cross-chain Message Tests ============

    function testHandleWithdraw_SufficientBalance() public {
        // Deposit first
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        // Simulate WITHDRAW message from Manager
        uint256 withdrawAmount = 500 * 10**18;
        bytes memory withdrawMsg = MessageTypes.encodeWithdraw(user, withdrawAmount, 500 * 10**18);

        vm.prank(address(xPort));
        vault.wmbReceive(withdrawMsg, bytes32(0), MANAGER_CHAIN_ID, manager);

        // User should receive tokens
        assertEq(token.balanceOf(user), 9500 * 10**18); // 10000 - 1000 + 500
        assertEq(vault.lastReportedAssets(), depositAmount - withdrawAmount);
    }

    function testHandleWithdraw_NeedsAdapterRecovery() public {
        // Deposit 1000
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        // Agent deposits 800 to strategy
        vm.prank(agent);
        vault.depositToStrategy(address(adapter), 800 * 10**18, "");

        // Now vault has 200 idle, 800 in adapter
        assertEq(token.balanceOf(address(vault)), 200 * 10**18);

        // Withdraw 500 → needs 300 from adapter
        bytes memory withdrawMsg = MessageTypes.encodeWithdraw(user, 500 * 10**18, 500 * 10**18);
        vm.prank(address(xPort));
        vault.wmbReceive(withdrawMsg, bytes32(0), MANAGER_CHAIN_ID, manager);

        // User should receive 500
        assertEq(token.balanceOf(user), 9500 * 10**18);
    }

    function testHandleWithdraw_PartialFailure() public {
        // Deposit 100
        uint256 depositAmount = 100 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        // Try to withdraw 200 (more than available, but Manager sent it)
        bytes memory withdrawMsg = MessageTypes.encodeWithdraw(user, 200 * 10**18, 200 * 10**18);
        vm.prank(address(xPort));
        vault.wmbReceive(withdrawMsg, bytes32(0), MANAGER_CHAIN_ID, manager);

        // User should receive 100 (all available)
        assertEq(token.balanceOf(user), 10000 * 10**18); // 10000 - 100 + 100
        // A WITHDRAW_FAILED message should have been sent for the remaining 100
    }

    // ============ Strategy Tests ============

    function testExecuteStrategy() public {
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        uint256 strategyAmount = 500 * 10**18;
        vm.prank(agent);
        vault.depositToStrategy(address(adapter), strategyAmount, "");

        assertEq(adapter.getPosition(address(vault)), strategyAmount);
    }

    function testWithdrawFromStrategy() public {
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        uint256 strategyAmount = 500 * 10**18;
        vm.startPrank(agent);
        vault.depositToStrategy(address(adapter), strategyAmount, "");
        vault.withdrawFromStrategy(address(adapter), strategyAmount, "");
        vm.stopPrank();

        assertEq(adapter.getPosition(address(vault)), 0);
    }

    function testHarvestStrategy() public {
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        vm.startPrank(agent);
        vault.depositToStrategy(address(adapter), 500 * 10**18, "");
        uint256 harvested = vault.harvestStrategy(address(adapter));
        vm.stopPrank();

        assertEq(harvested, 0); // MockAdapter returns 0
    }

    function testReportProfit() public {
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        vm.prank(agent);
        vault.reportProfit();

        assertEq(vault.lastReportedAssets(), depositAmount);
        assertEq(vault.lastReportTime(), block.timestamp);
    }

    // ============ Adapter Management Tests ============

    function testAddAdapter() public {
        address newAdapter = address(0x123);
        vm.prank(owner);
        vault.addAdapter(newAdapter);
        assertTrue(vault.approvedAdapters(newAdapter));
    }

    function testRemoveAdapter() public {
        vm.prank(owner);
        vault.removeAdapter(address(adapter));
        assertFalse(vault.approvedAdapters(address(adapter)));
    }

    function testUpdateAgent() public {
        address newAgent = address(0x456);
        vm.prank(owner);
        vault.setAgent(newAgent);
        assertEq(vault.agent(), newAgent);
    }

    // ============ Pause Tests ============

    function testPauseUnpause() public {
        vm.startPrank(owner);
        vault.pause();
        assertTrue(vault.paused());
        vault.unpause();
        assertFalse(vault.paused());
        vm.stopPrank();
    }

    function test_RevertWhen_DepositWhenPaused() public {
        vm.prank(owner);
        vault.pause();

        vm.startPrank(user);
        token.approve(address(vault), 1000 * 10**18);
        vm.expectRevert();
        vault.deposit(1000 * 10**18);
        vm.stopPrank();
    }

    // ============ Access Control Tests ============

    function test_RevertWhen_ExecuteStrategyNotAgent() public {
        vm.prank(user);
        vm.expectRevert();
        vault.depositToStrategy(address(adapter), 100 * 10**18, "");
    }

    function test_RevertWhen_ExecuteStrategyUnapprovedAdapter() public {
        vm.prank(agent);
        vm.expectRevert();
        vault.depositToStrategy(address(0x999), 100 * 10**18, "");
    }

    // ============ View Functions ============

    function testTotalAssets() public {
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        assertEq(vault.totalAssets(), depositAmount);
    }

    function testCurrentProfit() public {
        uint256 depositAmount = 1000 * 10**18;
        vm.startPrank(user);
        token.approve(address(vault), depositAmount);
        vault.deposit(depositAmount);
        vm.stopPrank();

        vm.prank(agent);
        vault.reportProfit();

        token.mint(address(vault), 100 * 10**18);

        assertEq(vault.currentProfit(), 100 * 10**18);
    }

    // ============ Registration Tests ============

    function testRegisterVault() public {
        uint256 targetChainId = 42161;
        address targetVault = address(0x123);

        vm.prank(owner);
        vault.registerVault(targetChainId, targetVault);
        assertEq(vault.vaultOnChain(targetChainId), targetVault);
    }

    function testRegisterVaults() public {
        uint256[] memory chainIds = new uint256[](2);
        chainIds[0] = 42161;
        chainIds[1] = 10;

        address[] memory vaultAddresses = new address[](2);
        vaultAddresses[0] = address(0x123);
        vaultAddresses[1] = address(0x456);

        vm.prank(owner);
        vault.registerVaults(chainIds, vaultAddresses);

        assertEq(vault.vaultOnChain(42161), address(0x123));
        assertEq(vault.vaultOnChain(10), address(0x456));
    }

    function testUnregisterVault() public {
        vm.startPrank(owner);
        vault.registerVault(42161, address(0x123));
        vault.unregisterVault(42161);
        vm.stopPrank();

        assertEq(vault.vaultOnChain(42161), address(0));
    }

    // ============ Bridge Adapter Tests ============

    function testAddBridgeAdapter() public {
        vm.prank(owner);
        vault.addBridgeAdapter(address(0x789));
        assertEq(vault.bridgeAdapterCount(), 1);
    }

    function testRemoveBridgeAdapter() public {
        vm.startPrank(owner);
        vault.addBridgeAdapter(address(0x789));
        vault.removeBridgeAdapter(address(0x789));
        vm.stopPrank();
        assertEq(vault.bridgeAdapterCount(), 0);
    }

    function testGetAllAdapters() public view {
        address[] memory adapters = vault.getAllAdapters();
        assertEq(adapters.length, 1);
        assertEq(adapters[0], address(adapter));
    }

    function testAdapterCount() public view {
        assertEq(vault.adapterCount(), 1);
    }

    function testAdapterAt() public view {
        assertEq(vault.adapterAt(0), address(adapter));
    }

    // ============ Revert Tests ============

    function test_RevertWhen_DepositZeroAmount() public {
        vm.prank(user);
        vm.expectRevert();
        vault.deposit(0);
    }

    function test_RevertWhen_DepositToStrategyZeroAmount() public {
        vm.prank(agent);
        vm.expectRevert();
        vault.depositToStrategy(address(adapter), 0, "");
    }

    function test_RevertWhen_WithdrawFromStrategyZeroAmount() public {
        vm.prank(agent);
        vm.expectRevert();
        vault.withdrawFromStrategy(address(adapter), 0, "");
    }

    function test_RevertWhen_HarvestUnapprovedAdapter() public {
        vm.prank(agent);
        vm.expectRevert();
        vault.harvestStrategy(address(0x999));
    }

    function test_RevertWhen_AddAdapterZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.addAdapter(address(0));
    }

    function test_RevertWhen_AddAdapterAlreadyApproved() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.addAdapter(address(adapter));
    }

    function test_RevertWhen_RemoveAdapterNotApproved() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.removeAdapter(address(0x999));
    }

    function test_RevertWhen_SetAgentZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.setAgent(address(0));
    }

    function test_RevertWhen_SetGasLimitZero() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.setGasLimit(0);
    }

    function test_RevertWhen_RegisterVaultSameChain() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.registerVault(block.chainid, address(0x123));
    }

    function test_RevertWhen_RegisterVaultZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.registerVault(42161, address(0));
    }

    function test_RevertWhen_UnregisterVaultSameChain() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.unregisterVault(block.chainid);
    }

    function test_RevertWhen_UnregisterVaultNotRegistered() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.unregisterVault(42161);
    }

    function test_RevertWhen_AddBridgeAdapterZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.addBridgeAdapter(address(0));
    }

    function test_RevertWhen_RemoveBridgeAdapterNotApproved() public {
        vm.prank(owner);
        vm.expectRevert();
        vault.removeBridgeAdapter(address(0x999));
    }

    function testSetGasLimit() public {
        vm.prank(owner);
        vault.setGasLimit(3000000);
        assertEq(vault.gasLimit(), 3000000);
    }
}
