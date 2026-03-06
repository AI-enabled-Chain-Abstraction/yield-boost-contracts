// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {Vault} from "../src/Vault.sol";

/**
 * @title UpgradeVault
 * @notice Script to upgrade Vault contract implementation
 * @dev This script:
 *      1. Deploys new Vault implementation
 *      2. Upgrades the proxy to point to new implementation
 *      3. Verifies the upgrade was successful
 *
 * Usage:
 *   forge script script/UpgradeVault.s.sol:UpgradeVault --rpc-url $RPC_URL --broadcast --verify
 *
 * Environment variables required:
 *   PRIVATE_KEY - Deployer/owner private key
 *   VAULT_PROXY_ADDRESS - Vault proxy address to upgrade
 *   RPC_URL - Chain RPC endpoint
 *   ETHERSCAN_API_KEY - Block explorer API key for verification (optional)
 */
contract UpgradeVault is Script {
    function run() external {
        // Load deployer private key
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        // Get Vault proxy address from environment
        address vaultProxy = vm.envAddress("VAULT_PROXY_ADDRESS");

        console.log("=== Upgrading Vault Contract ===");
        console.log("Deployer:", deployer);
        console.log("Vault Proxy:", vaultProxy);

        // Get current implementation address
        Vault vault = Vault(payable(vaultProxy));

        // Read implementation slot (ERC1967: bytes32(uint256(keccak256('eip1967.proxy.implementation')) - 1))
        bytes32 implSlot = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
        address currentImpl = address(uint160(uint256(vm.load(vaultProxy, implSlot))));

        console.log("Current implementation:", currentImpl);

        // Verify we're the owner
        address owner = vault.owner();
        console.log("Current owner:", owner);
        require(owner == deployer, "Script caller is not the owner");

        // Start broadcasting transactions
        vm.startBroadcast(deployerPrivateKey);

        // 1. Deploy new implementation
        console.log("\n=== Step 1: Deploying new implementation ===");
        Vault newImplementation = new Vault();
        console.log("New implementation deployed at:", address(newImplementation));

        // 2. Upgrade proxy to new implementation
        console.log("\n=== Step 2: Upgrading proxy ===");
        // Use low-level call to invoke upgradeTo (without AndCall)
        (bool success, ) = address(vault).call(
            abi.encodeWithSignature("upgradeTo(address)", address(newImplementation))
        );
        require(success, "Upgrade failed");
        console.log("Proxy upgraded successfully");

        vm.stopBroadcast();

        // 3. Verify upgrade
        console.log("\n=== Step 3: Verification ===");
        address newImpl = address(uint160(uint256(vm.load(vaultProxy, implSlot))));
        console.log("New implementation address:", newImpl);
        console.log("Expected address:", address(newImplementation));

        require(newImpl == address(newImplementation), "Upgrade verification failed");
        console.log("[OK] Upgrade verified successfully!");

        // 4. Display contract info
        console.log("\n=== Vault Info ===");
        console.log("Asset:", vault.asset());
        console.log("XPort:", vault.xPort());
        console.log("Manager:", vault.manager());
        console.log("Manager Chain ID:", vault.managerChainId());
        console.log("Agent:", vault.agent());
    }
}
