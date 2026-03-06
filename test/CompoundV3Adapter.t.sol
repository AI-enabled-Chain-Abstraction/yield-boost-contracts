// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {CompoundV3Adapter} from "../src/adapters/CompoundV3Adapter.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

// Mock ERC20 Token
contract MockERC20 is ERC20 {
    constructor() ERC20("Mock USDC", "USDC") {
        _mint(msg.sender, 1000000 * 10**6); // 1M USDC (6 decimals)
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

// Mock Comet (Compound V3)
contract MockComet is ERC20 {
    using SafeERC20 for ERC20;

    address private immutable _BASE_TOKEN;
    uint256 public totalBorrow;

    // Track accrued interest (simplified)
    uint256 private _interestRate = 100; // 1% (in basis points)

    constructor(address baseToken_) ERC20("Mock Comet", "cUSDCv3") {
        _BASE_TOKEN = baseToken_;
    }

    function baseToken() external view returns (address) {
        return _BASE_TOKEN;
    }

    function supply(address asset, uint256 amount) external {
        require(asset == _BASE_TOKEN, "MockComet: asset must be base token");

        // Transfer tokens from caller
        ERC20(_BASE_TOKEN).safeTransferFrom(msg.sender, address(this), amount);

        // Credit balance to caller
        _mint(msg.sender, amount);
    }

    function supplyTo(address dst, address asset, uint256 amount) external {
        require(asset == _BASE_TOKEN, "MockComet: asset must be base token");

        // Transfer tokens from caller
        ERC20(_BASE_TOKEN).safeTransferFrom(msg.sender, address(this), amount);

        // Credit balance to dst (not caller)
        _mint(dst, amount);
    }

    function withdraw(address asset, uint256 amount) external {
        require(asset == _BASE_TOKEN, "MockComet: asset must be base token");
        require(balanceOf(msg.sender) >= amount, "MockComet: insufficient balance");

        _burn(msg.sender, amount);

        // Transfer tokens to caller
        ERC20(_BASE_TOKEN).safeTransfer(msg.sender, amount);
    }

    function withdrawTo(address to, address asset, uint256 amount) external {
        require(asset == _BASE_TOKEN, "MockComet: asset must be base token");
        require(balanceOf(msg.sender) >= amount, "MockComet: insufficient balance");

        _burn(msg.sender, amount);

        // Transfer tokens to specified address
        ERC20(_BASE_TOKEN).safeTransfer(to, amount);
    }

    function withdrawFrom(address src, address to, address asset, uint256 amount) external {
        require(asset == _BASE_TOKEN, "MockComet: asset must be base token");
        require(balanceOf(src) >= amount, "MockComet: insufficient balance");

        _burn(src, amount);

        // Transfer tokens to specified address
        ERC20(_BASE_TOKEN).safeTransfer(to, amount);
    }

    function accrueAccount(address account) external {
        // Simulate interest accrual
        uint256 balance = balanceOf(account);
        if (balance > 0) {
            uint256 interest = (balance * _interestRate) / 10000;
            _mint(account, interest);

            // Mint interest tokens
            MockERC20(_BASE_TOKEN).mint(address(this), interest);
        }
    }

    // Helper function to simulate yield growth
    function simulateYield(address account, uint256 yieldAmount) external {
        _mint(account, yieldAmount);
        MockERC20(_BASE_TOKEN).mint(address(this), yieldAmount);
    }
}

contract CompoundV3AdapterTest is Test {
    CompoundV3Adapter public adapter;
    MockERC20 public usdc;
    MockComet public comet;

    address public vault = address(1);
    address public agent = address(2);
    address public user = address(3);

    function setUp() public {
        // Deploy mock USDC
        usdc = new MockERC20();

        // Deploy mock Comet
        comet = new MockComet(address(usdc));

        // Deploy CompoundV3Adapter
        adapter = new CompoundV3Adapter(
            address(usdc),
            address(comet)
        );

        // Setup balances
        usdc.mint(vault, 10000 * 10**6); // 10k USDC to vault
    }

    // ============ Constructor Tests ============

    function testConstructor() public view {
        assertEq(adapter.asset(), address(usdc));
        assertEq(adapter.comet(), address(comet));
        assertEq(adapter.baseToken(), address(usdc));
        assertTrue(adapter.enabled());
    }

    function testConstructorRevertsWithInvalidComet() public {
        vm.expectRevert("CompoundV3Adapter: invalid comet");
        new CompoundV3Adapter(address(usdc), address(0));
    }

    function testConstructorRevertsWithAssetMismatch() public {
        // Deploy another ERC20
        MockERC20 wrongToken = new MockERC20();

        // Try to create adapter with mismatched asset
        vm.expectRevert("CompoundV3Adapter: asset mismatch with comet base token");
        new CompoundV3Adapter(address(wrongToken), address(comet));
    }

    // ============ Deposit Tests ============

    function testDeposit() public {
        uint256 depositAmount = 1000 * 10**6; // 1000 USDC

        // Vault approves adapter
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        // Adapter deposits to Comet (balance should be credited to vault)
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check Comet balance
        assertEq(comet.balanceOf(vault), depositAmount);
        assertEq(adapter.getPosition(vault), depositAmount);
    }

    function testDepositEmitsEvent() public {
        uint256 depositAmount = 1000 * 10**6;

        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        // Expect Supplied event
        vm.expectEmit(true, true, true, true);
        emit CompoundV3Adapter.Supplied(depositAmount);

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

        // Check initial balance
        assertEq(comet.balanceOf(vault), depositAmount);

        // Now withdraw
        vm.startPrank(vault);
        uint256 vaultBalanceBefore = usdc.balanceOf(vault);

        comet.approve(address(adapter), type(uint256).max);
        adapter.withdraw(withdrawAmount, "");
        vm.stopPrank();

        // Check balances
        assertEq(comet.balanceOf(vault), depositAmount - withdrawAmount);
        assertEq(usdc.balanceOf(vault), vaultBalanceBefore + withdrawAmount);
        assertEq(adapter.getPosition(vault), depositAmount - withdrawAmount);
    }

    function testWithdrawEmitsEvent() public {
        uint256 depositAmount = 1000 * 10**6;
        uint256 withdrawAmount = 500 * 10**6;

        // First deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");

        comet.approve(address(adapter), type(uint256).max);

        // Expect Withdrawn event
        vm.expectEmit(true, true, true, true);
        emit CompoundV3Adapter.Withdrawn(withdrawAmount);

        adapter.withdraw(withdrawAmount, "");
        vm.stopPrank();
    }

    function testWithdrawRevertsWithInsufficientBalance() public {
        uint256 depositAmount = 1000 * 10**6;
        uint256 withdrawAmount = 2000 * 10**6; // More than deposited

        // First deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");

        // Try to withdraw more than deposited
        vm.expectRevert("CompoundV3Adapter: insufficient balance");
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

        // Check position
        assertEq(adapter.getPosition(vault), depositAmount);
        assertEq(adapter.totalAssets(vault), depositAmount);
    }

    function testGetPositionAfterYieldAccrual() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Simulate yield growth (10% = 100 USDC)
        uint256 yieldAmount = 100 * 10**6;
        comet.simulateYield(vault, yieldAmount);

        // Check position includes yield
        assertEq(adapter.getPosition(vault), depositAmount + yieldAmount);
    }

    // ============ Harvest Tests ============

    function testHarvest() public {
        // Harvest should return 0 for Compound V3 (auto-compounds)
        uint256 harvested = adapter.harvest();
        assertEq(harvested, 0);
    }

    // ============ View Function Tests ============

    function testViewFunctions() public view {
        assertEq(adapter.comet(), address(comet));
        assertEq(adapter.baseToken(), address(usdc));
        assertEq(adapter.getReceiptToken(), address(comet));
    }

    function testGetSupplyBalance() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check supply balance
        assertEq(adapter.getSupplyBalance(vault), depositAmount);
    }

    function testGetTotalSupplyAndBorrow() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check totals
        assertEq(adapter.getTotalSupply(), depositAmount);
        assertEq(adapter.getTotalBorrow(), 0); // No borrows in this test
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
}
