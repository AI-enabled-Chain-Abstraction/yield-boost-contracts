// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {YBToken} from "../src/YBToken.sol";

contract YBTokenTest is Test {
    YBToken public ybToken;
    address public manager = address(1);
    address public user = address(2);

    function setUp() public {
        ybToken = new YBToken("Yield Boost USDT", "ybUSDT", 6, manager);
    }

    function testConstructor() public view {
        assertEq(ybToken.name(), "Yield Boost USDT");
        assertEq(ybToken.symbol(), "ybUSDT");
        assertEq(ybToken.decimals(), 6);
        assertEq(ybToken.manager(), manager);
    }

    function testMint() public {
        vm.prank(manager);
        ybToken.mint(user, 1000e6);
        assertEq(ybToken.balanceOf(user), 1000e6);
        assertEq(ybToken.totalSupply(), 1000e6);
    }

    function testBurn() public {
        vm.prank(manager);
        ybToken.mint(user, 1000e6);

        vm.prank(manager);
        ybToken.burn(user, 400e6);

        assertEq(ybToken.balanceOf(user), 600e6);
        assertEq(ybToken.totalSupply(), 600e6);
    }

    function test_RevertWhen_MintNotManager() public {
        vm.prank(user);
        vm.expectRevert("YBToken: caller is not manager");
        ybToken.mint(user, 1000e6);
    }

    function test_RevertWhen_BurnNotManager() public {
        vm.prank(manager);
        ybToken.mint(user, 1000e6);

        vm.prank(user);
        vm.expectRevert("YBToken: caller is not manager");
        ybToken.burn(user, 500e6);
    }

    function test_RevertWhen_ConstructorZeroManager() public {
        vm.expectRevert("YBToken: invalid manager");
        new YBToken("Test", "TEST", 18, address(0));
    }
}
