// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {Manager} from "../src/Manager.sol";

/**
 * @title UpgradeManager
 * @notice Script to upgrade Manager contract implementation
 * @dev This script:
 *      1. Deploys new Manager implementation
 *      2. Upgrades the proxy to point to new implementation
 *      3. Verifies the upgrade was successful
 *
 * Usage:
 *   forge script script/UpgradeManager.s.sol --rpc-url $WANCHAIN_RPC_URL --broadcast --verify
 *
 * Environment variables required:
 *   PRIVATE_KEY - Deployer/owner private key
 *   WANCHAIN_RPC_URL - Wanchain RPC endpoint
 *   MANAGER_PROXY - Manager proxy address (0xCe35da413b0e69bE2BE0F7423392ab84184391f5)
 *   WANCHAIN_API_KEY - WanScan API key for verification (optional)
 */
contract UpgradeManager is Script {
    function run() external {
        // Load deployer private key
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address managerProxy = vm.envAddress("MANAGER_PROXY");

        address deployer = vm.addr(deployerPrivateKey);

        console.log("=== Upgrading Manager Contract ===");
        console.log("Deployer:", deployer);
        console.log("Manager Proxy:", managerProxy);

        // Get current implementation address
        Manager manager = Manager(managerProxy);

        // Read implementation slot (ERC1967: bytes32(uint256(keccak256('eip1967.proxy.implementation')) - 1))
        bytes32 implSlot = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
        address currentImpl = address(uint160(uint256(vm.load(managerProxy, implSlot))));

        console.log("Current implementation:", currentImpl);

        // Verify we're the owner
        address owner = manager.owner();
        console.log("Current owner:", owner);
        require(owner == deployer, "Script caller is not the owner");

        // Start broadcasting transactions
        vm.startBroadcast(deployerPrivateKey);

        // 1. Deploy new implementation
        console.log("\n=== Step 1: Deploying new implementation ===");
        Manager newImplementation = new Manager();
        console.log("New implementation deployed at:", address(newImplementation));

        // 2. Upgrade proxy to new implementation
        console.log("\n=== Step 2: Upgrading proxy ===");
        // Use low-level call to invoke upgradeTo (without AndCall)
        (bool success, ) = address(manager).call(
            abi.encodeWithSignature("upgradeTo(address)", address(newImplementation))
        );
        require(success, "Upgrade failed");
        console.log("Proxy upgraded successfully");

        vm.stopBroadcast();

        // 3. Verify upgrade
        console.log("\n=== Step 3: Verification ===");
        address newImpl = address(uint160(uint256(vm.load(managerProxy, implSlot))));
        console.log("New implementation address:", newImpl);
        console.log("Expected address:", address(newImplementation));

        require(newImpl == address(newImplementation), "Upgrade verification failed");
        console.log("[OK] Upgrade verified successfully!");


        console.log("\n=== Upgrade Complete ===");
        console.log("Summary:");
        console.log("- Old implementation:", currentImpl);
        console.log("- New implementation:", address(newImplementation));
        console.log("- Proxy address:", managerProxy);
        console.log("\nNext steps:");
        console.log("1. Verify the new implementation on WanScan");
        console.log("2. Test with a real deposit transaction");
        console.log("3. Monitor the Manager contract for successful message processing");
    }
}
