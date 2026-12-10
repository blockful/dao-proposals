// SPDX-License-Identifier: UNLICENSED
pragma solidity >=0.8.25 <0.9.0;

import { IV4FeePolicy } from "./IV4FeePolicy.sol";

struct PoolKey {
    address currency0;
    address currency1;
    uint24 fee;
    int24 tickSpacing;
    address hooks;
}

interface IV4FeeAdapter {
    event PolicyUpdated(address indexed oldPolicy, address indexed newPolicy);

    function owner() external view returns (address);

    function policy() external view returns (IV4FeePolicy);

    function getFee(PoolKey calldata key) external view returns (uint24);

    function setPolicy(IV4FeePolicy newPolicy) external;

    function batchTriggerFeeUpdate(PoolKey[] calldata keys) external;
}
