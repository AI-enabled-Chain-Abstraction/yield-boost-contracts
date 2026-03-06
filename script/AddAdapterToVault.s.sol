// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {Vault} from "../src/Vault.sol";

/**
 * @title AddAdapterToVaultScript
 * @notice Add an adapter to Vault's whitelist
 * @dev This script should be run after deploying an adapter
 */
contract AddAdapterToVaultScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Adding adapter to Vault with account:", deployer);

        // Get configuration parameters from environment variables
        address vaultAddress = vm.envAddress("VAULT_ADDRESS");
        address adapterAddress = vm.envAddress("ADAPTER_ADDRESS");

        console.log("Vault:", vaultAddress);
        console.log("Adapter:", adapterAddress);

        vm.startBroadcast(deployerPrivateKey);

        Vault vault = Vault(payable(vaultAddress));

        // Check if adapter is already approved
        bool isApproved = vault.approvedAdapters(adapterAddress);

        if (isApproved) {
            console.log("Adapter is already approved");
        } else {
            // Add adapter to whitelist
            vault.addAdapter(adapterAddress);
            console.log("Adapter added to whitelist");
        }

        vm.stopBroadcast();

        // Verify the adapter was added
        bool verified = vault.approvedAdapters(adapterAddress);
        console.log("\n=== Verification ===");
        console.log("Adapter approved:", verified);

        if (verified) {
            console.log("Success! Adapter can now be used by the Agent");
        } else {
            console.log("Error: Adapter was not added to whitelist");
        }
    }
}
