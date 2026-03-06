// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test, console} from "forge-std/Test.sol";
import {MessageTypes} from "../src/libraries/MessageTypes.sol";

contract TestDecodeIssue is Test {
    function testCorrectDecode() public view {
        bytes memory data = abi.encode(
            MessageTypes.MessageType.DEPOSIT,
            MessageTypes.DepositMessage({
                user: address(0x2fb4D46372Ea1748ec3c29Bd2C7B536019DF5200),
                amount: 1000000,
                asset: address(0xdAC17F958D2ee523a2206206994597C13D831ec7),
                timestamp: 1765962311
            })
        );
        
        console.log("Test 1: Wrong way (what Manager does):");
        try this.decodeWrongWay(data) {
            console.log("SUCCESS");
        } catch {
            console.log("FAILED - this is the problem!");
        }
        
        console.log("\nTest 2: Correct way:");
        try this.decodeCorrectWay(data) {
            console.log("SUCCESS");
        } catch {
            console.log("FAILED");
        }
    }
    
    function decodeWrongWay(bytes calldata data) external pure {
        // This is what Manager does - trying to decode as (MessageType, bytes)
        (MessageTypes.MessageType msgType, ) = abi.decode(data, (MessageTypes.MessageType, bytes));
        require(msgType == MessageTypes.MessageType.DEPOSIT, "Wrong type");
    }
    
    function decodeCorrectWay(bytes calldata data) external pure {
        // This is the correct way
        (MessageTypes.MessageType msgType, MessageTypes.DepositMessage memory depositMsg) = abi.decode(
            data,
            (MessageTypes.MessageType, MessageTypes.DepositMessage)
        );
        require(msgType == MessageTypes.MessageType.DEPOSIT, "Wrong type");
        require(depositMsg.amount == 1000000, "Wrong amount");
    }
}
