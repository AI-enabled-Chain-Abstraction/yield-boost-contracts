// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

/**
 * @title Create2Deployer
 * @notice Deploy contracts using CREATE2 to ensure same contract address across different EVM chains
 * @dev Achieves cross-chain address uniformity through deterministic salt and bytecode
 */
contract Create2Deployer {
    event ContractDeployed(address indexed deployedAddress, bytes32 indexed salt);

    /**
     * @notice Deploy contract using CREATE2
     * @param salt Salt value for generating deterministic address
     * @param bytecode Contract bytecode
     * @return deployed Deployed contract address
     */
    function deploy(bytes32 salt, bytes memory bytecode) external returns (address deployed) {
        assembly {
            deployed := create2(0, add(bytecode, 0x20), mload(bytecode), salt)
        }
        require(deployed != address(0), "Create2Deployer: deployment failed");
        
        emit ContractDeployed(deployed, salt);
    }

    /**
     * @notice Compute address of contract to be deployed
     * @param salt Salt value
     * @param bytecode Contract bytecode
     * @return predicted Predicted contract address
     */
    function computeAddress(bytes32 salt, bytes memory bytecode) external view returns (address predicted) {
        bytes32 hash = keccak256(
            abi.encodePacked(
                bytes1(0xff),
                address(this),
                salt,
                keccak256(bytecode)
            )
        );
        predicted = address(uint160(uint256(hash)));
    }

    /**
     * @notice Compute address of contract to be deployed (using bytecode hash)
     * @param salt Salt value
     * @param bytecodeHash Hash of contract bytecode
     * @return predicted Predicted contract address
     */
    function computeAddressWithHash(bytes32 salt, bytes32 bytecodeHash) external view returns (address predicted) {
        bytes32 hash = keccak256(
            abi.encodePacked(
                bytes1(0xff),
                address(this),
                salt,
                bytecodeHash
            )
        );
        predicted = address(uint160(uint256(hash)));
    }
}
