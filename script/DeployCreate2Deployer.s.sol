// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {Create2Deployer} from "../src/Create2Deployer.sol";

/**
 * @title DeployCreate2DeployerScript
 * @notice Deploy the Create2Deployer contract
 * @dev This contract itself should have the same address across different chains, so it is recommended to use the same deployer address and nonce
 */
contract DeployCreate2DeployerScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying Create2Deployer with account:", deployer);
        console.log("Account nonce:", vm.getNonce(deployer));

        vm.startBroadcast(deployerPrivateKey);

        Create2Deployer create2Deployer = new Create2Deployer();
        console.log("Create2Deployer deployed at:", address(create2Deployer));

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("Create2Deployer:", address(create2Deployer));
    }
}
