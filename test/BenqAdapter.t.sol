// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {BenqAdapter} from "../src/adapters/BenqAdapter.sol";
import {CompoundV2BaseAdapter} from "../src/adapters/CompoundV2BaseAdapter.sol";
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

// Mock CToken (Compound v2 fork)
contract MockCToken is ERC20 {
    using SafeERC20 for ERC20;

    address private immutable _UNDERLYING;
    uint256 private _exchangeRate;

    uint256 private constant INITIAL_EXCHANGE_RATE = 200000000000000; // 0.02 (scaled by 1e18)

    constructor(address underlying_) ERC20("Mock cUSDC", "cUSDC") {
        _UNDERLYING = underlying_;
        _exchangeRate = INITIAL_EXCHANGE_RATE;
    }

    function mint(uint256 mintAmount) external returns (uint256) {
        // Transfer underlying from caller
        ERC20(_UNDERLYING).safeTransferFrom(msg.sender, address(this), mintAmount);

        // Calculate cTokens to mint based on exchange rate
        // cTokens = mintAmount * 1e18 / exchangeRate
        uint256 cTokensToMint = (mintAmount * 1e18) / _exchangeRate;

        // Mint cTokens to caller
        _mint(msg.sender, cTokensToMint);

        return 0; // NO_ERROR
    }

    function redeem(uint256 redeemTokens) external returns (uint256) {
        // Calculate underlying to return
        uint256 underlyingAmount = (redeemTokens * _exchangeRate) / 1e18;

        // Burn cTokens from caller
        _burn(msg.sender, redeemTokens);

        // Transfer underlying to caller
        ERC20(_UNDERLYING).safeTransfer(msg.sender, underlyingAmount);

        return 0; // NO_ERROR
    }

    function redeemUnderlying(uint256 redeemAmount) external returns (uint256) {
        // Calculate cTokens to burn
        uint256 cTokensToBurn = (redeemAmount * 1e18) / _exchangeRate;

        // Burn cTokens from caller
        _burn(msg.sender, cTokensToBurn);

        // Transfer underlying to caller
        ERC20(_UNDERLYING).safeTransfer(msg.sender, redeemAmount);

        return 0; // NO_ERROR
    }

    function balanceOfUnderlying(address owner) external view returns (uint256) {
        uint256 cTokenBalance = balanceOf(owner);
        if (cTokenBalance == 0) return 0;

        // underlying = cTokenBalance * exchangeRate / 1e18
        return (cTokenBalance * _exchangeRate) / 1e18;
    }

    function exchangeRateCurrent() external view returns (uint256) {
        return _exchangeRate;
    }

    function exchangeRateStored() external view returns (uint256) {
        return _exchangeRate;
    }

    // Helper function to simulate yield growth by increasing exchange rate
    function simulateYield(uint256 newExchangeRate) external {
        require(newExchangeRate > _exchangeRate, "MockCToken: new rate must be higher");

        // Calculate additional underlying needed to support new exchange rate
        uint256 totalCTokenSupply = totalSupply();
        if (totalCTokenSupply > 0) {
            uint256 currentUnderlying = (totalCTokenSupply * _exchangeRate) / 1e18;
            uint256 newUnderlying = (totalCTokenSupply * newExchangeRate) / 1e18;
            uint256 additionalUnderlying = newUnderlying - currentUnderlying;

            // Mint additional underlying to this cToken to simulate yield
            MockERC20(_UNDERLYING).mint(address(this), additionalUnderlying);
        }

        _exchangeRate = newExchangeRate;
    }

    function underlying() external view returns (address) {
        return _UNDERLYING;
    }
}

contract BenqAdapterTest is Test {
    BenqAdapter public adapter;
    MockERC20 public usdc;
    MockCToken public cToken;

    address public vault = address(1);
    address public agent = address(2);
    address public user = address(3);

    function setUp() public {
        // Deploy mock USDC
        usdc = new MockERC20();

        // Deploy mock cToken
        cToken = new MockCToken(address(usdc));

        // Deploy BenqAdapter
        adapter = new BenqAdapter(
            address(usdc),
            address(cToken)
        );

        // Setup balances
        usdc.mint(vault, 10000 * 10**6); // 10k USDC to vault
    }

    // ============ Constructor Tests ============

    function testConstructor() public view {
        assertEq(adapter.asset(), address(usdc));
        assertEq(adapter.cToken(), address(cToken));
        assertTrue(adapter.enabled());
    }

    function testConstructorRevertsWithInvalidCToken() public {
        vm.expectRevert("CompoundV2BaseAdapter: invalid cToken");
        new BenqAdapter(address(usdc), address(0));
    }

    // ============ Deposit Tests ============

    function testDeposit() public {
        uint256 depositAmount = 1000 * 10**6; // 1000 USDC

        // Vault approves adapter
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        uint256 vaultCTokenBalanceBefore = cToken.balanceOf(vault);

        // Adapter deposits to cToken (cTokens should be credited to vault)
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check cToken balance increased
        uint256 vaultCTokenBalanceAfter = cToken.balanceOf(vault);
        assertGt(vaultCTokenBalanceAfter, vaultCTokenBalanceBefore);

        // Check position reflects deposit
        assertGt(adapter.getPosition(vault), 0);
    }

    function testDepositEmitsEvent() public {
        uint256 depositAmount = 1000 * 10**6;

        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);

        // Calculate expected cTokens
        uint256 exchangeRate = cToken.exchangeRateCurrent();
        uint256 expectedCTokens = (depositAmount * 1e18) / exchangeRate;

        // Expect Minted event
        vm.expectEmit(true, true, true, true);
        emit CompoundV2BaseAdapter.Minted(depositAmount, expectedCTokens);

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
        assertGt(positionBefore, 0);

        // Now withdraw
        vm.startPrank(vault);
        uint256 vaultBalanceBefore = usdc.balanceOf(vault);

        // Calculate cTokens needed
        uint256 cTokensNeeded = (withdrawAmount * 1e18) / cToken.exchangeRateCurrent();

        // Approve adapter to take cTokens
        cToken.approve(address(adapter), cTokensNeeded);

        adapter.withdraw(withdrawAmount, "");
        vm.stopPrank();

        // Check USDC balance increased
        uint256 vaultBalanceAfter = usdc.balanceOf(vault);
        assertGt(vaultBalanceAfter, vaultBalanceBefore);

        // Check position decreased
        uint256 positionAfter = adapter.getPosition(vault);
        assertLt(positionAfter, positionBefore);
    }

    function testWithdrawEmitsEvent() public {
        uint256 depositAmount = 1000 * 10**6;
        uint256 withdrawAmount = 500 * 10**6;

        // First deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");

        // Calculate cTokens needed
        uint256 exchangeRate = cToken.exchangeRateCurrent();
        uint256 cTokensNeeded = (withdrawAmount * 1e18) / exchangeRate;

        // Approve adapter
        cToken.approve(address(adapter), cTokensNeeded);

        // Expect Redeemed event
        vm.expectEmit(false, false, false, false);
        emit CompoundV2BaseAdapter.Redeemed(withdrawAmount);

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

        // Try to withdraw more than deposited (fails on cToken transfer)
        vm.expectRevert("ERC20: insufficient allowance");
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

        // Check position (should be approximately equal to deposit amount)
        uint256 position = adapter.getPosition(vault);
        assertApproxEqAbs(position, depositAmount, 1000); // Allow small rounding difference
    }

    function testGetPositionAfterYieldAccrual() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        uint256 positionBefore = adapter.getPosition(vault);

        // Simulate yield growth (increase exchange rate by 10%)
        uint256 oldRate = cToken.exchangeRateStored();
        uint256 newRate = (oldRate * 110) / 100;
        cToken.simulateYield(newRate);

        // Check position increased
        uint256 positionAfter = adapter.getPosition(vault);
        assertGt(positionAfter, positionBefore);

        // Position should be approximately 10% higher
        assertApproxEqAbs(positionAfter, (positionBefore * 110) / 100, 1000);
    }

    // ============ Harvest Tests ============

    function testHarvest() public {
        // Harvest should return 0 for BENQ (auto-compounds via exchange rate)
        uint256 harvested = adapter.harvest();
        assertEq(harvested, 0);
    }

    // ============ View Function Tests ============

    function testViewFunctions() public view {
        assertEq(adapter.cToken(), address(cToken));
        assertEq(adapter.getReceiptToken(), address(cToken));
    }

    function testGetCTokenBalance() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check cToken balance
        uint256 cTokenBalance = adapter.getCTokenBalance(vault);
        assertGt(cTokenBalance, 0);
    }

    function testGetUnderlyingBalance() public {
        uint256 depositAmount = 1000 * 10**6;

        // Deposit
        vm.startPrank(vault);
        usdc.approve(address(adapter), depositAmount);
        adapter.deposit(depositAmount, "");
        vm.stopPrank();

        // Check underlying balance
        uint256 underlyingBalance = adapter.getUnderlyingBalance(vault);
        assertApproxEqAbs(underlyingBalance, depositAmount, 1000);
    }

    function testGetExchangeRate() public {
        uint256 exchangeRate = adapter.getExchangeRate();
        assertGt(exchangeRate, 0);

        uint256 storedRate = adapter.getStoredExchangeRate();
        assertEq(exchangeRate, storedRate);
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

        // Step 2: Simulate yield
        uint256 oldRate = cToken.exchangeRateStored();
        uint256 newRate = (oldRate * 120) / 100; // 20% yield
        cToken.simulateYield(newRate);

        // Step 3: Check position with yield
        uint256 position = adapter.getPosition(vault);
        assertGt(position, depositAmount);

        // Step 4: Withdraw all
        uint256 cTokenBalance = cToken.balanceOf(vault);
        cToken.approve(address(adapter), cTokenBalance);

        uint256 underlyingBalance = cToken.balanceOfUnderlying(vault);
        adapter.withdraw(underlyingBalance, "");

        vm.stopPrank();

        // Step 5: Verify vault received more than deposited
        uint256 finalBalance = usdc.balanceOf(vault);
        assertGt(finalBalance, 9000 * 10**6); // Started with 10k, deposited 1k, withdrew with yield
    }
}
