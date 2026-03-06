// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {Vault} from "../src/Vault.sol";
import {BaseAdapter} from "../src/adapters/BaseAdapter.sol";
import {BaseBridgeAdapter} from "../src/adapters/BaseBridgeAdapter.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MessageTypes} from "../src/libraries/MessageTypes.sol";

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

// Mock Adapter for Native Coin
contract MockNativeAdapter is BaseAdapter {
    uint256 private _position;

    constructor() BaseAdapter(address(0)) {}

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

    receive() external payable {}
}

contract MockNativeBridgeAdapter is BaseBridgeAdapter {
    event MockBridged(address token, uint256 amount, uint256 toChainId, address toVault, uint256 valueSent);

    function _bridge(
        address token,
        uint256 amount,
        uint256 toChainId,
        address toVault,
        bytes calldata /*data*/
    ) internal override returns (bool) {
        emit MockBridged(token, amount, toChainId, toVault, msg.value);
        return true;
    }
}

contract VaultNativeTest is Test {
    Vault public vaultImpl;
    Vault public vault;
    MockXPort public xPort;
    MockNativeAdapter public adapter;
    MockNativeBridgeAdapter public bridgeAdapter;

    address public owner = address(1);
    address public agent = address(2);
    address public manager = address(3);
    address public user = address(4);

    uint256 public constant MANAGER_CHAIN_ID = 888;

    function setUp() public {
        vm.startPrank(owner);

        xPort = new MockXPort();

        vaultImpl = new Vault();
        bytes memory initData = abi.encodeWithSelector(
            Vault.initialize.selector,
            owner,
            address(xPort),
            manager,
            MANAGER_CHAIN_ID,
            agent
        );

        ERC1967Proxy proxy = new ERC1967Proxy(address(vaultImpl), initData);
        vault = Vault(payable(address(proxy)));

        // Set asset to native coin
        vault.setAsset(address(0));

        // Deploy Mock Adapters
        adapter = new MockNativeAdapter();
        vault.addAdapter(address(adapter));

        bridgeAdapter = new MockNativeBridgeAdapter();
        vault.addBridgeAdapter(address(bridgeAdapter));

        vm.stopPrank();

        // Give user some ETH
        vm.deal(user, 1000 ether);
        vm.deal(agent, 100 ether);
    }

    // ============ Deposit Tests ============

    function testNativeDeposit() public {
        uint256 depositAmount = 10 ether;

        vm.startPrank(user);
        
        uint256 balanceBefore = user.balance;

        vm.expectEmit(true, false, false, true);
        emit Vault.Deposited(user, depositAmount, block.timestamp);

        vault.deposit{value: depositAmount}(depositAmount);
        
        assertEq(address(vault).balance, depositAmount);
        assertEq(user.balance, balanceBefore - depositAmount);
        
        vm.stopPrank();
    }

    function test_RevertWhen_NativeDepositValueMismatch() public {
        uint256 depositAmount = 10 ether;
        vm.startPrank(user);
        
        vm.expectRevert("Vault: msg.value must match amount");
        vault.deposit{value: 5 ether}(depositAmount);
        
        vm.stopPrank();
    }

    function testNativeDepositFor() public {
        uint256 depositAmount = 10 ether;
        address recipient = address(0x99);

        vm.prank(user);
        vault.depositFor{value: depositAmount}(recipient, depositAmount);
        
        assertEq(address(vault).balance, depositAmount);
    }

    // ============ Withdrawal Tests ============

    function testNativeHandleWithdraw_SufficientBalance() public {
        uint256 depositAmount = 10 ether;
        vm.prank(user);
        vault.deposit{value: depositAmount}(depositAmount);

        uint256 withdrawAmount = 5 ether;
        bytes memory withdrawMsg = MessageTypes.encodeWithdraw(user, withdrawAmount, 5 ether);

        uint256 userBalBefore = user.balance;

        vm.prank(address(xPort));
        vault.wmbReceive(withdrawMsg, bytes32(0), MANAGER_CHAIN_ID, manager);

        assertEq(user.balance, userBalBefore + withdrawAmount);
        assertEq(address(vault).balance, depositAmount - withdrawAmount);
    }

    function testNativeHandleWithdraw_NeedsAdapterRecovery() public {
        uint256 depositAmount = 10 ether;
        vm.prank(user);
        vault.deposit{value: depositAmount}(depositAmount);

        // Agent deposits 8 ether to strategy
        vm.prank(agent);
        vault.depositToStrategy(address(adapter), 8 ether, "");

        // Idle = 2 ether. Strategy = 8 ether.
        assertEq(address(vault).balance, 2 ether);

        // Withdraw 5 ether → needs 3 ether from adapter
        bytes memory withdrawMsg = MessageTypes.encodeWithdraw(user, 5 ether, 5 ether);

        uint256 userBalBefore = user.balance;

        vm.prank(address(xPort));
        vault.wmbReceive(withdrawMsg, bytes32(0), MANAGER_CHAIN_ID, manager);

        assertEq(user.balance, userBalBefore + 5 ether);
        // Adapter received 8 ether, returned all 8.
        // Vault had 2 idle. Vault got 8 from adapter. Total 10. Sent 5 to user. Left: 5 ether.
        assertEq(address(vault).balance, 5 ether);
    }

    // ============ Strategy Tests ============

    function testNativeExecuteStrategy() public {
        uint256 depositAmount = 10 ether;
        vm.prank(user);
        vault.deposit{value: depositAmount}(depositAmount);

        uint256 strategyAmount = 5 ether;

        vm.prank(agent);
        vault.depositToStrategy(address(adapter), strategyAmount, "");

        // Adapter should have received exactly 5 ether
        assertEq(address(adapter).balance, 5 ether);
        // Vault idle balance should be 10 - 5 = 5 ether
        assertEq(address(vault).balance, 5 ether);
    }

    function testNativeWithdrawFromStrategy() public {
        uint256 depositAmount = 10 ether;
        vm.prank(user);
        vault.deposit{value: depositAmount}(depositAmount);

        uint256 strategyAmount = 5 ether;
        vm.prank(agent);
        vault.depositToStrategy(address(adapter), strategyAmount, "");

        uint256 vaultBalBefore = address(vault).balance;
        
        vm.prank(agent);
        vault.withdrawFromStrategy(address(adapter), 3 ether, "");

        // Vault should get all ETH from adapter? Wait, BaseAdapter withdraw for native coin sends its ENTIRE balance!
        // Adapter had 5 ether. It sends 5 ether back. 
        assertEq(address(vault).balance, vaultBalBefore + 5 ether);
        assertEq(address(adapter).balance, 0);
    }

    // ============ Bridge Tests ============

    function testNativeBridgeOut() public {
        uint256 depositAmount = 10 ether;
        vm.prank(user);
        vault.deposit{value: depositAmount}(depositAmount);

        uint256 bridgeAmount = 5 ether;
        uint256 fee = 1 ether;
        uint256 toChainId = 42161;
        
        vm.expectEmit(false, false, false, true);
        // Note: the exact parameters depend on MockNativeBridgeAdapter
        // It emits MockBridged(token, amount, toChainId, toVault, valueSent)
        emit MockNativeBridgeAdapter.MockBridged(address(0), bridgeAmount, toChainId, address(vault), bridgeAmount + fee);
        
        vm.prank(agent);
        vault.bridgeOut{value: fee}(
            address(bridgeAdapter),
            bridgeAmount,
            toChainId,
            bridgeAmount,
            ""
        );

        // Vault balance should have decreased by 5 ether. The fee was paid by agent.
        assertEq(address(vault).balance, 5 ether);
    }
}
