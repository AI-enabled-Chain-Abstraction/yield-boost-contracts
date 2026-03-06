// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test, console} from "forge-std/Test.sol";
import {MessageTypes} from "../src/libraries/MessageTypes.sol";

contract TestCorrectEncode is Test {
    function testEncodeDeposit() public pure {
        bytes memory correctData = abi.encode(
            MessageTypes.MessageType.DEPOSIT,
            MessageTypes.DepositMessage({
                user: address(0x2fb4D46372Ea1748ec3c29Bd2C7B536019DF5200),
                amount: 1000000,
                asset: address(0xdAC17F958D2ee523a2206206994597C13D831ec7),
                timestamp: 1765962311
            })
        );
        
        console.log("Correct encoded length:", correctData.length);
        console.logBytes(correctData);
        
        // Also test your data
        bytes memory yourData = hex"00000000000000000000000000000000000000000000000000000000000000000000000000000000000000002fb4d46372ea1748ec3c29bd2c7b536019df520000000000000000000000000000000000000000000000000000000000000f4240000000000000000000000000dac17f958d2ee523a2206206994597c13d831ec70000000000000000000000000000000000000000000000000000000069427247";
        console.log("\nYour data length:", yourData.length);
        console.logBytes(yourData);
    }
}
