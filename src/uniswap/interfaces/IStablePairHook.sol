// SPDX-License-Identifier: UNLICENSED
pragma solidity >=0.8.25 <0.9.0;

interface IStablePairHook {
    struct StableFeeConfig {
        uint24 k;
        uint24 optimalFeeE6;
        uint8 targetMultiplier;
        uint160 referenceSqrtPriceX96;
    }

    function batchUpdateFeeConfig(bytes32[] calldata poolIds, StableFeeConfig[] calldata feeConfigs) external;
}
