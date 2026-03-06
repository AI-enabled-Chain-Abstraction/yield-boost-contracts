// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {WanLendAdapter} from "../src/adapters/WanLendAdapter.sol";

/**
 * @title DeployWanLendAdapterScript
 * @notice Deploy WanLendAdapter contract (on each chain with WanLend)
 * @dev Deploy separate adapter for each asset on each chain
 */
contract DeployWanLendAdapterScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying WanLendAdapter with account:", deployer);

        // Get configuration parameters from environment variables
        address assetAddress = vm.envAddress("ASSET_ADDRESS");
        address cTokenAddress = vm.envAddress("C_TOKEN_ADDRESS");

        console.log("Asset:", assetAddress);
        console.log("CToken:", cTokenAddress);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy WanLendAdapter
        WanLendAdapter adapter = new WanLendAdapter(
            assetAddress,
            cTokenAddress
        );

        console.log("WanLendAdapter deployed at:", address(adapter));

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("WanLendAdapter:", address(adapter));
        console.log("Asset:", assetAddress);
        console.log("CToken:", cTokenAddress);
        console.log("\nNext steps:");
        console.log("1. Call Vault.addAdapter(", address(adapter), ") to whitelist this adapter");
        console.log("2. Verify the contract if on public network");
    }
}
