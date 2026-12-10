// SPDX-License-Identifier: UNLICENSED
pragma solidity >=0.8.25 <0.9.0;

interface IV4FeePolicy {
    function owner() external view returns (address);

    function feeSetter() external view returns (address);

    function defaultFee() external view returns (uint24);

    function rulesets(address hook) external view returns (address);
}

interface IV4StaticCurveRuleset {
    function feeBucketsLength() external view returns (uint256);

    function feeBucket(uint256 index) external view returns (uint24 lpFeeFloor, uint24 alphaPips, uint32 betaPips);

    function getFeeForLpFee(uint24 lpFee) external view returns (uint24);
}

interface IV4AggregatorHookRuleset {
    function owner() external view returns (address);

    function VOLATILE_PAIR_FEE() external view returns (uint24);

    function STABLE_PAIR_FEE() external view returns (uint24);
}
