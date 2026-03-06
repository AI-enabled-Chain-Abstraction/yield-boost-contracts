// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {Create2Deployer} from "../src/Create2Deployer.sol";
import {Vault} from "../src/Vault.sol";

/**
 * @title DeployVaultImplementationScript
 * @notice Deploy the Vault implementation contract
 * @dev Use CREATE2 to ensure the same address on all chains so that all Vault proxies share the same implementation
 */
contract DeployVaultImplementationScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying Vault Implementation with account:", deployer);

        // Get configuration parameters
        address create2DeployerAddress = vm.envAddress("CREATE2_DEPLOYER_ADDRESS");

        vm.startBroadcast(deployerPrivateKey);

        Create2Deployer create2Deployer = Create2Deployer(create2DeployerAddress);

        // Deploy Vault implementation using CREATE2 (ensure the same address across chains)
        bytes32 implSalt = keccak256(abi.encodePacked("VaultImplementationV10"));
        bytes memory implBytecode = type(Vault).creationCode;
        address implPredictedAddress = create2Deployer.computeAddress(implSalt, implBytecode);
        
        address vaultImpl;
        if (implPredictedAddress.code.length > 0) {
            console.log("Vault implementation already deployed at:", implPredictedAddress);
            vaultImpl = implPredictedAddress;
        } else {
            vaultImpl = create2Deployer.deploy(implSalt, implBytecode);
            console.log("Vault implementation deployed at:", vaultImpl);
            require(vaultImpl == implPredictedAddress, "Implementation address mismatch");
        }

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("Vault Implementation:", vaultImpl);
        console.log("\nThis implementation can be shared by all Vault proxies on this chain");
    }
}
