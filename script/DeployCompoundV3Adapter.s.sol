// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {CompoundV3Adapter} from "../src/adapters/CompoundV3Adapter.sol";

/**
 * @title DeployCompoundV3AdapterScript
 * @notice Deploy CompoundV3Adapter contract (on each chain with Compound V3)
 * @dev Deploy separate adapter for each Comet market on each chain
 *
 * Environment variables required:
 * - PRIVATE_KEY: Deployer private key
 * - ASSET_ADDRESS: Base asset address (e.g., USDC)
 * - COMET_ADDRESS: Comet contract address for the specific market
 *
 * Example usage:
 * forge script script/DeployCompoundV3Adapter.s.sol --rpc-url $RPC_URL --broadcast --verify
 */
contract DeployCompoundV3AdapterScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying CompoundV3Adapter with account:", deployer);

        // Get configuration parameters from environment variables
        address assetAddress = vm.envAddress("ASSET_ADDRESS");
        address cometAddress = vm.envAddress("COMET_ADDRESS");

        console.log("Asset (Base Token):", assetAddress);
        console.log("Comet Contract:", cometAddress);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy CompoundV3Adapter
        CompoundV3Adapter adapter = new CompoundV3Adapter(
            assetAddress,
            cometAddress
        );

        console.log("CompoundV3Adapter deployed at:", address(adapter));

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("CompoundV3Adapter:", address(adapter));
        console.log("Asset (Base Token):", assetAddress);
        console.log("Comet Contract:", cometAddress);
        console.log("\nNext steps:");
        console.log("1. Call Vault.addAdapter(", address(adapter), ") to whitelist this adapter");
        console.log("2. Verify the contract on block explorer if on public network");
        console.log("\nNote: Compound V3 markets are asset-specific:");
        console.log("- USDC Comet: For USDC lending/borrowing");
        console.log("- WETH Comet: For WETH lending/borrowing");
        console.log("- Each Comet instance supports ONE base asset");
    }
}
