// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {Create2Deployer} from "../src/Create2Deployer.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Vault} from "../src/Vault.sol";

/**
 * @title DeployVaultScript
 * @notice Deploy the Vault contract using CREATE2 (on each Spoke chain)
 * @dev Use CREATE2 to ensure the same asset has the same Vault address across different chains
 */
contract DeployVaultScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying Vault with account:", deployer);

        // Get configuration parameters
        address create2DeployerAddress = vm.envAddress("CREATE2_DEPLOYER_ADDRESS");
        address vaultImpl = vm.envAddress("VAULT_IMPLEMENTATION_ADDRESS");
        string memory assetSymbol = vm.envString("ASSET_SYMBOL");
        address asset = vm.envAddress("ASSET_ADDRESS");
        address xPort = vm.envAddress("XPORT_ADDRESS");
        address manager = vm.envAddress("MANAGER_ADDRESS");
        uint256 managerChainId = vm.envUint("MANAGER_CHAIN_ID");
        address agent = vm.envAddress("AGENT_ADDRESS");

        console.log("Using Vault Implementation:", vaultImpl);

        vm.startBroadcast(deployerPrivateKey);

        Create2Deployer create2Deployer = Create2Deployer(create2DeployerAddress);

        // Deploy Vault proxy using CREATE2 (with initialization)
        // Salt is based on the asset symbol to ensure the same asset has the same address across chains
        bytes32 vaultSalt = keccak256(abi.encodePacked("VaultProxy", assetSymbol));
        
        // Create proxy bytecode with initialization data
        bytes memory initData = abi.encodeWithSelector(
            Vault.initialize.selector,
            deployer,  // initialOwner
            xPort,
            manager,
            managerChainId,
            agent
        );
        bytes memory vaultProxyBytecode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(address(vaultImpl), initData)
        );
        
        // Precompute address
        address predictedAddress = create2Deployer.computeAddress(vaultSalt, vaultProxyBytecode);
        console.log("Predicted Vault proxy address:", predictedAddress);
        
        // Check whether the address has already been deployed
        address vaultProxyAddress;
        bool isNewDeployment = false;
        if (predictedAddress.code.length > 0) {
            console.log("Vault proxy already deployed at:", predictedAddress);
            vaultProxyAddress = predictedAddress;
        } else {
            // Deploy
            vaultProxyAddress = create2Deployer.deploy(vaultSalt, vaultProxyBytecode);
            console.log("Vault proxy deployed at:", vaultProxyAddress);
            require(vaultProxyAddress == predictedAddress, "Address mismatch");
            isNewDeployment = true;
        }

        // Set asset immediately after deployment to prevent front-running attacks
        if (isNewDeployment) {
            Vault vault = Vault(payable(vaultProxyAddress));
            
            // Vault is already initialized during deployment, only need to set asset
            vault.setAsset(asset);
            console.log("Asset set successfully");
            console.log("Deployment and initialization completed in the same transaction - protected from front-running!");
        } else {
            console.log("Vault already deployed, skipping asset setup");
        }

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("Asset Symbol:", assetSymbol);
        console.log("Vault Implementation:", address(vaultImpl));
        console.log("Vault Proxy:", vaultProxyAddress);
        console.log("Salt:", vm.toString(vaultSalt));
        if (isNewDeployment) {
            console.log("\n=== Initialization Summary ===");
            console.log("Asset:", asset);
            console.log("XPort:", xPort);
            console.log("Manager:", manager);
            console.log("Manager Chain ID:", managerChainId);
            console.log("Agent:", agent);
            console.log("\nDeployment and initialization completed in a single transaction - protected from front-running!");
        }
    }
}
