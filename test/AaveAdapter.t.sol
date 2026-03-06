// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {AaveAdapter} from "../src/adapters/AaveAdapter.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

// Mock ERC20 Token
contract MockERC20 is ERC20 {
    uint8 private _decimals;

    constructor(string memory name, string memory symbol, uint8 decimals_) ERC20(name, symbol) {
        _decimals = decimals_;
        _mint(msg.sender, 1000000 * 10**decimals_); // 1M tokens
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

// Mock aToken (Aave V3)
contract MockAToken is ERC20 {
    address private immutable _UNDERLYING;

    constructor(address underlying_) ERC20("Mock aUSDC", "aUSDC") {
        _UNDERLYING = underlying_;
    }

    function underlying() external view returns (address) {
        return _UNDERLYING;
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    // Simulate yield growth by minting additional aTokens
    function simulateYield(address account, uint256 yieldAmount) external {
        _mint(account, yieldAmount);
    }

    // Burn aTokens
    function burn(address account, uint256 amount) external {
        _burn(account, amount);
    }
}

// Mock Aave Pool
contract MockAavePool {
    using SafeERC20 for ERC20;

    mapping(address => address) private _aTokens;

    function setAToken(address asset, address aToken) external {
        _aTokens[asset] = aToken;
    }

    function supply(address asset, uint256 amount, address onBehalfOf, uint16 /*referralCode*/) external {
        // Transfer underlying from caller
        ERC20(asset).safeTransferFrom(msg.sender, address(this), amount);

        // Mint aTokens to onBehalfOf (1:1 for simplicity)
        MockAToken(_aTokens[asset]).simulateYield(onBehalfOf, amount);
    }

    function withdraw(address asset, uint256 amount, address to) external returns (uint256) {
        // In AaveAdapter._withdraw, aTokens are first transferred from vault to adapter
        // Then adapter approves pool and calls withdraw
        // Pool burns the aTokens from msg.sender (adapter in this case)
        address aToken = _aTokens[asset];

        // Burn aTokens from msg.sender (the adapter)
        MockAToken(aToken).burn(msg.sender, amount);

        // Transfer underlying to recipient (adapter will transfer to vault)
        ERC20(asset).safeTransfer(to, amount);

        return amount;
    }
}

contract AaveAdapterTest is Test {
    AaveAdapter public adapter;
    MockERC20 public usdc;
    MockAToken public aToken;
    MockAavePool public aavePool;

    address public vault = address(1);
    address public agent = address(2);
    address public user = address(3);

    function setUp() public {
        // Deploy mock USDC
        usdc = new MockERC20("Mock USDC", "USDC", 6);

        // Deploy mock aToken
        aToken = new MockAToken(address(usdc));

        // Deploy mock Aave Pool
        aavePool = new MockAavePool();
        aavePool.setAToken(address(usdc), address(aToken));

        // Deploy AaveAdapter
        adapter = new AaveAdapter(
            address(usdc),
            address(aavePool),
            address(aToken)
        );

        // Setup balances
        usdc.mint(vault, 10000 * 10**6); // 10k USDC to vault
    }

    // ============ Constructor Tests ============

    function testConstructor() public view {
        assertEq(adapter.asset(), address(usdc));
        assertEq(adapter.aavePool(), address(aavePool));
        assertEq(adapter.aToken(), address(aToken));
        assertTrue(adapter.enabled());
    }

    function testConstructorRevertsWithInvalidPool() public {
        vm.expectRevert("AaveAdapter: invalid aave pool");
        new AaveAdapter(address(usdc), address(0), address(aToken));
    }

    function testConstructorRevertsWithInvalidAToken() public {
        vm.expectRevert("AaveAdapter: invalid aToken");
        new AaveAdapter(address(usdc), address(aavePool), address(0));
    }

    // ============ Deposit Tests ============

    function testDeposit() public {
        uint256 depositAmount = 1000 * 10**6; // 1000 USDC

        // Vault approves adapter
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        uint256 vaultATokenBalanceBefore = aToken.balanceOf(vault);

        // Adapter deposits to Aave (aTokens should be credited to vault)
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check aToken balance increased
        uint256 vaultATokenBalanceAfter = aToken.balanceOf(vault);
        assertEq(vaultATokenBalanceAfter - vaultATokenBalanceBefore, depositAmount);

        // Check position reflects deposit
        assertEq(adapter.getPosition(vault), depositAmount);
    }

    function testDepositEmitsEvent() public {
        uint256 depositAmount = 1000 * 10**6;

        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        // Expect Supplied event
        vm.expectEmit(true, true, true, true);
        emit AaveAdapter.Supplied(depositAmount);

        adapter.deposit(depositAmount, "");
        vm.stopPrank();
    }

    function testDepositRevertsWhenDisabled() public {
        // Disable adapter
        adapter.disable();

        uint256 depositAmount = 1000 * 10**6;

        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        vm.expectRevert("BaseAdapter: adapter is disabled");
        adapter.deposit(depositAmount, "");
        vm.stopPrank();
    }

    function testDepositRevertsWithZeroAmount() public {
        vm.startPrank(vault);
        vm.expectRevert("BaseAdapter: amount must be greater than 0");
        adapter.deposit(0, "");
        vm.stopPrank();
    }

    // ============ Withdraw Tests ============

    function testWithdraw() public {
        uint256 depositAmount = 1000 * 10**6;
        uint256 withdrawAmount = 500 * 10**6;

        // First deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check initial position
        uint256 positionBefore = adapter.getPosition(vault);
        assertEq(positionBefore, depositAmount);

        // Now withdraw
        vm.startPrank(vault);
        uint256 vaultBalanceBefore = usdc.balanceOf(vault);

        // Approve adapter to take aTokens
        aToken.approve(address(adapter), withdrawAmount);

        adapter.withdraw(withdrawAmount, "");
        vm.stopPrank();

        // Check USDC balance increased
        uint256 vaultBalanceAfter = usdc.balanceOf(vault);
        assertEq(vaultBalanceAfter - vaultBalanceBefore, withdrawAmount);

        // Check position decreased
        uint256 positionAfter = adapter.getPosition(vault);
        assertEq(positionBefore - positionAfter, withdrawAmount);
    }

    function testWithdrawEmitsEvent() public {
        uint256 depositAmount = 1000 * 10**6;
        uint256 withdrawAmount = 500 * 10**6;

        // First deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");

        // Approve adapter
        aToken.approve(address(adapter), withdrawAmount);

        // Expect Withdrawn event
        vm.expectEmit(false, false, false, true);
        emit AaveAdapter.Withdrawn(withdrawAmount);

        adapter.withdraw(withdrawAmount, "");
        vm.stopPrank();
    }

    // ============ Position Tests ============

    function testGetPosition() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check position (should be equal to deposit amount)
        uint256 position = adapter.getPosition(vault);
        assertEq(position, depositAmount);
    }

    function testGetPositionAfterYieldAccrual() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        uint256 positionBefore = adapter.getPosition(vault);

        // Simulate yield growth (10% = 100 USDC)
        uint256 yieldAmount = 100 * 10**6;
        aToken.simulateYield(vault, yieldAmount);

        // Check position increased
        uint256 positionAfter = adapter.getPosition(vault);
        assertEq(positionAfter - positionBefore, yieldAmount);
    }

    // ============ Harvest Tests ============

    function testHarvest() public {
        // Harvest should return 0 for Aave (auto-compounds)
        uint256 harvested = adapter.harvest();
        assertEq(harvested, 0);
    }

    // ============ View Function Tests ============

    function testViewFunctions() public view {
        assertEq(adapter.aavePool(), address(aavePool));
        assertEq(adapter.aToken(), address(aToken));
        assertEq(adapter.getReceiptToken(), address(aToken));
    }

    function testGetATokenBalance() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check aToken balance
        uint256 aTokenBalance = adapter.getATokenBalance(vault);
        assertEq(aTokenBalance, depositAmount);
    }

    // ============ Admin Tests ============

    function testDisableAndEnable() public {
        assertTrue(adapter.enabled());

        adapter.disable();
        assertFalse(adapter.enabled());

        adapter.enable();
        assertTrue(adapter.enabled());
    }

    function testEmergencyWithdraw() public {
        // Give adapter some USDC first
        uint256 amount = 1000 * 10**6;
        usdc.mint(address(adapter), amount);

        uint256 adapterBalance = usdc.balanceOf(address(adapter));
        address recipient = address(999);

        // Emergency withdraw
        adapter.emergencyWithdraw(address(usdc), recipient, adapterBalance);

        // Check balance transferred
        assertEq(usdc.balanceOf(recipient), adapterBalance);
        assertEq(usdc.balanceOf(address(adapter)), 0);
    }

    // ============ Integration Tests ============

    function testFullDepositWithdrawCycle() public {
        uint256 depositAmount = 1000 * 10**6;

        // Step 1: Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");

        // Step 2: Simulate yield (20%)
        uint256 yieldAmount = 200 * 10**6;
        aToken.simulateYield(vault, yieldAmount);
        // Also give the pool enough USDC to cover the yield withdrawal
        usdc.mint(address(aavePool), yieldAmount);

        // Step 3: Check position with yield
        uint256 position = adapter.getPosition(vault);
        assertEq(position, depositAmount + yieldAmount);

        // Step 4: Withdraw all
        uint256 aTokenBalance = aToken.balanceOf(vault);
        aToken.approve(address(adapter), aTokenBalance);

        adapter.withdraw(aTokenBalance, "");

        vm.stopPrank();

        // Step 5: Verify vault received more than deposited
        uint256 finalBalance = usdc.balanceOf(vault);
        assertGt(finalBalance, 9000 * 10**6); // Started with 10k, deposited 1k, withdrew with yield
    }
}
