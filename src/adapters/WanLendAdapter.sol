// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {CompoundV2BaseAdapter} from "./CompoundV2BaseAdapter.sol";

/**
 * @title WanLendAdapter
 * @notice WanLend protocol adapter (Compound v2 fork)
 * @dev Deposits funds into WanLend to earn yield, ensures funds can only flow back to Vault
 */
contract WanLendAdapter is CompoundV2BaseAdapter {
    constructor(
        address asset_,
        address cToken_
    ) CompoundV2BaseAdapter(asset_, cToken_) {}
}
