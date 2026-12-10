// SPDX-License-Identifier: UNLICENSED
pragma solidity >=0.8.25 <0.9.0;

interface IVolatilePairHook {
    struct VolatileFeeConfig {
        uint24 restingSpreadE6;
        uint24 backrunCaptureFractionE6;
        uint24 midFadeRateE6;
        uint24 maxMidFadeE6;
        uint24 skewRateE6;
        uint24 maxSkewStepE6;
        uint24 maxSkewE6;
        uint24 backrunThresholdE6;
        uint24 restoreFractionE6;
        uint24 restoreThresholdE6;
    }

    struct VolatileFeeState {
        uint40 blockNumber;
        uint160 sqrtPriceTopX96;
        uint24 askPermFeeE6;
        uint24 tempFeeE6;
        bool tempOnBid;
    }

    struct PoolKey {
        address currency0;
        address currency1;
        uint24 fee;
        int24 tickSpacing;
        address hooks;
    }

    error AccessControlUnauthorizedAccount(address account, bytes32 neededRole);
    error InvalidInitialization();
    error UUPSUnauthorizedCallContext();

    event Upgraded(address indexed implementation);

    function feeConfig(bytes32 poolId) external view returns (VolatileFeeConfig memory);
    function feeState(bytes32 poolId) external view returns (VolatileFeeState memory);
    function getFee(PoolKey calldata key) external view returns (uint24 feeE6ZeroForOne, uint24 feeE6OneForZero);
    function hasRole(bytes32 role, address account) external view returns (bool);
    function initialize(address admin, address poolInitializer, address configManager) external;
    function maxTempFeeBlockGap() external view returns (uint256);
    function poolManager() external view returns (address);
    function proxiableUUID() external view returns (bytes32);
    function upgradeToAndCall(address newImplementation, bytes calldata data) external payable;
}
