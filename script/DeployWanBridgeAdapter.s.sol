// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {WanBridgeAdapter} from "../src/adapters/WanBridgeAdapter.sol";

/**
 * @title DeployWanBridgeAdapterScript
 * @notice Deploy WanBridgeAdapter contract
 * @dev Deploy adapter for WanBridge cross-chain bridge
 */
contract DeployWanBridgeAdapterScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying WanBridgeAdapter with account:", deployer);

        // Get configuration parameters from environment variables
        address wanBridgeAddress = vm.envAddress("WAN_BRIDGE_ADDRESS");

        console.log("WanBridge:", wanBridgeAddress);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy WanBridgeAdapter
        WanBridgeAdapter adapter = new WanBridgeAdapter(
            wanBridgeAddress
        );

        console.log("WanBridgeAdapter deployed at:", address(adapter));

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("WanBridgeAdapter:", address(adapter));
        console.log("WanBridge:", wanBridgeAddress);
        console.log("\nNext steps:");
        console.log("1. Call Vault.addBridgeAdapter(", address(adapter), ") to whitelist this bridge adapter");
        console.log("2. Verify the contract if on public network");
    }
}
