// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console} from "forge-std/Script.sol";
import {Manager} from "../src/Manager.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

/**
 * @title DeployManagerScript
 * @notice Deploy the Manager contract (on Wanchain)
 */
contract DeployManagerScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying Manager with account:", deployer);

        vm.startBroadcast(deployerPrivateKey);

        // Get XPort address
        address xPort = vm.envAddress("XPORT_ADDRESS");

        // 1. Deploy Manager implementation
        Manager managerImpl = new Manager();
        console.log("Manager implementation deployed at:", address(managerImpl));

        // 2. Deploy and initialize Manager proxy
        bytes memory managerInitData = abi.encodeWithSelector(
            Manager.initialize.selector,
            xPort
        );
        
        ERC1967Proxy managerProxy = new ERC1967Proxy(
            address(managerImpl),
            managerInitData
        );
        console.log("Manager proxy deployed at:", address(managerProxy));
        console.log("Manager initialized with XPort:", xPort);

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("Manager Implementation:", address(managerImpl));
        console.log("Manager Proxy:", address(managerProxy));
        console.log("XPort:", xPort);
    }
}
