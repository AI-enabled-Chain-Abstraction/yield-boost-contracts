// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {Create2Deployer} from "../src/Create2Deployer.sol";

// Simple test contract
contract SimpleContract {
    uint256 public value;

    constructor(uint256 _value) {
        value = _value;
    }
}

contract Create2DeployerTest is Test {
    Create2Deployer public deployer;

    function setUp() public {
        deployer = new Create2Deployer();
    }

    function testDeploy() public {
        bytes32 salt = keccak256("test_salt");
        uint256 initValue = 42;
        
        // Get contract bytecode
        bytes memory bytecode = abi.encodePacked(
            type(SimpleContract).creationCode,
            abi.encode(initValue)
        );

        // Predict address
        address predicted = deployer.computeAddress(salt, bytecode);

        // Deploy contract
        address deployed = deployer.deploy(salt, bytecode);

        // Verify address matches prediction
        assertEq(deployed, predicted);

        // Verify contract logic
        SimpleContract deployedContract = SimpleContract(deployed);
        assertEq(deployedContract.value(), initValue);
    }

    function testComputeAddress() public view {
        bytes32 salt = keccak256("test_salt");
        bytes memory bytecode = type(SimpleContract).creationCode;

        address predicted = deployer.computeAddress(salt, bytecode);
        
        // Verify address is not zero
        assertTrue(predicted != address(0));
    }

    function testComputeAddressWithHash() public view {
        bytes32 salt = keccak256("test_salt");
        bytes memory bytecode = type(SimpleContract).creationCode;
        bytes32 bytecodeHash = keccak256(bytecode);

        address predicted1 = deployer.computeAddress(salt, bytecode);
        address predicted2 = deployer.computeAddressWithHash(salt, bytecodeHash);

        // Both methods should return the same address
        assertEq(predicted1, predicted2);
    }

    function testDeterministicAddress() public {
        bytes32 salt = keccak256("deterministic_test");
        uint256 initValue = 100;
        bytes memory bytecode = abi.encodePacked(
            type(SimpleContract).creationCode,
            abi.encode(initValue)
        );

        // First deployment
        address deployed1 = deployer.deploy(salt, bytecode);

        // Deploy a new Create2Deployer
        Create2Deployer deployer2 = new Create2Deployer();
        
        // Predict address using the same salt
        address predicted = deployer2.computeAddress(salt, bytecode);

        // Addresses should differ because deployer addresses are different
        assertTrue(deployed1 != predicted);
    }

    function test_RevertWhen_DeployTwice() public {
        bytes32 salt = keccak256("duplicate_test");
        uint256 initValue = 200;
        bytes memory bytecode = abi.encodePacked(
            type(SimpleContract).creationCode,
            abi.encode(initValue)
        );

        // First deployment
        deployer.deploy(salt, bytecode);

        // Second deployment should fail
        vm.expectRevert();
        deployer.deploy(salt, bytecode);
    }
}
