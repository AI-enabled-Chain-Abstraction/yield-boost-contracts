// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {BenqAdapter} from "../src/adapters/BenqAdapter.sol";

/**
 * @title DeployBenqAdapterScript
 * @notice Deploy BenqAdapter contract (on each chain with BENQ)
 * @dev Deploy separate adapter for each asset on each chain
 */
contract DeployBenqAdapterScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying BenqAdapter with account:", deployer);

        // Get configuration parameters from environment variables
        address assetAddress = vm.envAddress("ASSET_ADDRESS");
        address cTokenAddress = vm.envAddress("C_TOKEN_ADDRESS");

        console.log("Asset:", assetAddress);
        console.log("CToken:", cTokenAddress);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy BenqAdapter
        BenqAdapter adapter = new BenqAdapter(
            assetAddress,
            cTokenAddress
        );

        console.log("BenqAdapter deployed at:", address(adapter));

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("BenqAdapter:", address(adapter));
        console.log("Asset:", assetAddress);
        console.log("CToken:", cTokenAddress);
        console.log("\nNext steps:");
        console.log("1. Call Vault.addAdapter(", address(adapter), ") to whitelist this adapter");
        console.log("2. Verify the contract if on public network");
    }
}
