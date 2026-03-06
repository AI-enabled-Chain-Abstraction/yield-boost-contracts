// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/**
 * @title YBToken
 * @notice Receipt token for yield-boost protocol (e.g., ybUSDT, ybUSDC)
 * @dev Only the Manager contract can mint/burn. Decimals match the underlying asset.
 */
contract YBToken is ERC20 {
    address public immutable manager;
    uint8 private immutable _decimals;

    modifier onlyManager() {
        require(msg.sender == manager, "YBToken: caller is not manager");
        _;
    }

    constructor(
        string memory name_,
        string memory symbol_,
        uint8 decimals_,
        address manager_
    ) ERC20(name_, symbol_) {
        require(manager_ != address(0), "YBToken: invalid manager");
        manager = manager_;
        _decimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function mint(address to, uint256 amount) external onlyManager {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyManager {
        _burn(from, amount);
    }
}
