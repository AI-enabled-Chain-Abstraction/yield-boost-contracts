// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {Vault} from "../src/Vault.sol";
import {Create2Deployer} from "../src/Create2Deployer.sol";

/**
 * @title UpgradeVaultWithCreate2
 * @notice Script to upgrade Vault contract implementation using CREATE2
 * @dev This script:
 *      1. Deploys new Vault implementation using CREATE2 (ensures same address across chains)
 *      2. Upgrades the proxy to point to new implementation
 *      3. Verifies the upgrade was successful
 *
 * Usage:
 *   forge script script/UpgradeVaultWithCreate2.s.sol:UpgradeVaultWithCreate2 --rpc-url $RPC_URL --broadcast --verify
 *
 * Environment variables required:
 *   PRIVATE_KEY - Deployer/owner private key
 *   VAULT_PROXY_ADDRESS - Vault proxy address to upgrade
 *   CREATE2_DEPLOYER_ADDRESS - Create2Deployer contract address
 *   RPC_URL - Chain RPC endpoint
 *   ETHERSCAN_API_KEY - Block explorer API key for verification (optional)
 *
 * Note: Update IMPL_VERSION when deploying a new implementation version
 */
contract UpgradeVaultWithCreate2 is Script {
    // Update this version number when deploying a new implementation
    string public constant IMPL_VERSION = "V6";

    function run() external {
        // Load deployer private key
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        // Get addresses from environment
        address vaultProxy = vm.envAddress("VAULT_PROXY_ADDRESS");
        address create2DeployerAddress = vm.envAddress("CREATE2_DEPLOYER_ADDRESS");

        console.log("=== Upgrading Vault Contract (CREATE2) ===");
        console.log("Deployer:", deployer);
        console.log("Vault Proxy:", vaultProxy);
        console.log("Implementation Version:", IMPL_VERSION);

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

        Create2Deployer create2Deployer = Create2Deployer(create2DeployerAddress);

        // 1. Deploy new implementation using CREATE2
        console.log("\n=== Step 1: Deploying new implementation with CREATE2 ===");
        bytes32 implSalt = keccak256(abi.encodePacked("VaultImplementation", IMPL_VERSION));
        bytes memory implBytecode = type(Vault).creationCode;
        address implPredictedAddress = create2Deployer.computeAddress(implSalt, implBytecode);
        
        console.log("Predicted implementation address:", implPredictedAddress);
        
        address newImplementation;
        if (implPredictedAddress.code.length > 0) {
            console.log("Implementation already deployed at:", implPredictedAddress);
            newImplementation = implPredictedAddress;
        } else {
            newImplementation = create2Deployer.deploy(implSalt, implBytecode);
            console.log("New implementation deployed at:", newImplementation);
            require(newImplementation == implPredictedAddress, "Implementation address mismatch");
        }

        // 2. Upgrade proxy to new implementation
        console.log("\n=== Step 2: Upgrading proxy ===");
        // Use low-level call to invoke upgradeTo (without AndCall)
        (bool success, ) = address(vault).call(
            abi.encodeWithSignature("upgradeTo(address)", newImplementation)
        );
        require(success, "Upgrade failed");
        console.log("Proxy upgraded successfully");

        vm.stopBroadcast();

        // 3. Verify upgrade
        console.log("\n=== Step 3: Verification ===");
        address newImpl = address(uint160(uint256(vm.load(vaultProxy, implSlot))));
        console.log("New implementation address:", newImpl);
        console.log("Expected address:", newImplementation);

        require(newImpl == newImplementation, "Upgrade verification failed");
        console.log("[OK] Upgrade verified successfully!");

        // 4. Display contract info
        console.log("\n=== Vault Info ===");
        console.log("Asset:", vault.asset());
        console.log("XPort:", vault.xPort());
        console.log("Manager:", vault.manager());
        console.log("Manager Chain ID:", vault.managerChainId());
        console.log("Agent:", vault.agent());
        console.log("\n[IMPORTANT] Deploy this same script on other chains to upgrade all Vaults to the same implementation address!");
    }
}
