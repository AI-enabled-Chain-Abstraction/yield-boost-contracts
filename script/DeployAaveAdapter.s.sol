// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {AaveAdapter} from "../src/adapters/AaveAdapter.sol";

/**
 * @title DeployAaveAdapterScript
 * @notice Deploy AaveAdapter contract (on each chain with Aave V3)
 * @dev Deploy separate adapter for each asset on each chain
 */
contract DeployAaveAdapterScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying AaveAdapter with account:", deployer);

        // Get configuration parameters from environment variables
        address assetAddress = vm.envAddress("ASSET_ADDRESS");
        address aavePoolAddress = vm.envAddress("AAVE_POOL_ADDRESS");
        address aTokenAddress = vm.envAddress("A_TOKEN_ADDRESS");

        console.log("Asset:", assetAddress);
        console.log("Aave Pool:", aavePoolAddress);
        console.log("aToken:", aTokenAddress);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy AaveAdapter
        AaveAdapter adapter = new AaveAdapter(
            assetAddress,
            aavePoolAddress,
            aTokenAddress
        );

        console.log("AaveAdapter deployed at:", address(adapter));

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("AaveAdapter:", address(adapter));
        console.log("Asset:", assetAddress);
        console.log("Aave Pool:", aavePoolAddress);
        console.log("aToken:", aTokenAddress);
        console.log("\nNext steps:");
        console.log("1. Call Vault.addAdapter(", address(adapter), ") to whitelist this adapter");
        console.log("2. Verify the contract if on public network");
    }
}
