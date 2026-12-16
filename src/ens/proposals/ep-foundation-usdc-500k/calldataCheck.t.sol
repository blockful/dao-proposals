// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Test } from "@forge-std/src/Test.sol";
import { IERC20 } from "@forge-std/src/interfaces/IERC20.sol";

import { ENSConstants } from "@ens/Constants.sol";
import { SafeHelper } from "@ens/helpers/SafeHelper.sol";
import { ISafe } from "@ens/interfaces/ISafe.sol";
import { ISecurityCouncil } from "@ens/interfaces/ISecurityCouncil.sol";
import { ITimelock } from "@ens/interfaces/ITimelock.sol";

interface ISafeNonce {
    function nonce() external view returns (uint256);
}

/**
 * @title ENS Foundation: 500,000 USDC from the Endowment
 * @notice https://discuss.ens.domains/t/ens-foundation-reports/22510/8
 *
 * Scheduled on the Endowment timelock by the Foundation Safe (nonce 1) on 2026-12-10, so it is not
 * a DAO vote. Execute is permissionless after the 9-day delay (2026-12-19 22:21:59 UTC).
 *
 * safeTransaction.json is the executed Foundation Safe transaction, from the Safe API.
 */
contract Proposal_ENS_Foundation_USDC_500K_Test is Test, SafeHelper {
    string private constant SAFE_TX_JSON = "src/ens/proposals/ep-foundation-usdc-500k/safeTransaction.json";

    // ─── Endowment
    address private constant SAFE = ENSConstants.ENDOWMENT_SAFE;
    // Owns the Endowment Safe (9-day delay)
    address private constant ENDOWMENT_TIMELOCK = 0x0bcC3dA6aD796F59288C0961602675E88A2B406C;
    // ENS Foundation Safe, schedules on the Endowment timelock
    address private constant FOUNDATION = 0x9C7dB6B1085ec4D07f75c0BD91AD3FcD368fA19E;
    // Security Council veto on the Endowment timelock, owned by the Security Council Safe
    address private constant SECURITY_COUNCIL_VETO = 0x0A9387643ce6291f8C545286675D76bCd0Ba3EdD;
    address private constant SECURITY_COUNCIL_SAFE = 0x7101B78638e34444F0a5AdE9e1149fbEeC029931;

    // ─── Transfer
    // Paxos deposit address: an EOA, funded for gas and swept by Paxos on 2026-12-03
    address private constant RECIPIENT = 0x83D6560d099F335bF649F5073fc3aa79247AC4D6;
    uint256 private constant AMOUNT = 500_000 * 10 ** ENSConstants.USDC_DECIMALS;

    // ─── Timelock op
    bytes32 private constant SALT = "ENS-500K-USDC-TO-FOUNDATION";
    bytes32 private constant OPERATION_ID = 0x424c95ac4901ca132a8a7df3536bb44e77ab943f58d7a2016702980532b2ba11;
    uint256 private constant SCHEDULE_BLOCK = 26_602_760;
    uint256 private constant REVIEW_BLOCK = 26_642_400;
    uint256 private constant READY_AT = 1_797_718_919;

    IERC20 private constant usdc = IERC20(ENSConstants.USDC);
    ITimelock private constant endowmentTimelock = ITimelock(payable(ENDOWMENT_TIMELOCK));

    /// @notice Replays the Foundation Safe's bytes from the block before they were scheduled.
    function test_schedule() public {
        vm.createSelectFork({ blockNumber: SCHEDULE_BLOCK - 1, urlOrAlias: "mainnet" });
        _assertControl();
        assertFalse(endowmentTimelock.isOperation(OPERATION_ID), "not scheduled yet");

        string memory json = vm.readFile(SAFE_TX_JSON);
        bytes memory scheduled = vm.parseJsonBytes(json, ".data");
        assertEq(vm.parseJsonAddress(json, ".safe"), FOUNDATION, "from the Foundation Safe");
        assertEq(vm.parseJsonAddress(json, ".to"), ENDOWMENT_TIMELOCK, "to the Endowment timelock");
        assertEq(vm.parseJsonUint(json, ".value"), 0, "no ETH");
        assertEq(vm.parseJsonUint(json, ".operation"), 0, "call, not delegatecall");
        assertEq(
            scheduled,
            abi.encodeCall(ITimelock.schedule, (SAFE, 0, _generateCallData(), bytes32(0), SALT, 9 days)),
            "schedule calldata"
        );

        vm.prank(FOUNDATION);
        (bool ok,) = ENDOWMENT_TIMELOCK.call(scheduled);
        assertTrue(ok, "schedule");
        assertTrue(endowmentTimelock.isOperationPending(OPERATION_ID), "same operation id as on chain");
    }

    /// @notice Executes the operation that is pending on chain, after the delay.
    function test_execute() public {
        _forkPending();
        _assertControl();
        bytes memory execData = _generateCallData();

        uint256 safeBefore = usdc.balanceOf(SAFE);
        uint256 recipientBefore = usdc.balanceOf(RECIPIENT);
        uint256 ethBefore = SAFE.balance;
        uint256 nonceBefore = ISafeNonce(SAFE).nonce();
        assertGe(safeBefore, AMOUNT, "idle USDC covers the transfer");
        assertEq(RECIPIENT.code.length, 0, "recipient is an EOA");

        vm.expectRevert(bytes("TimelockController: operation is not ready"));
        endowmentTimelock.execute(SAFE, 0, execData, bytes32(0), SALT);

        vm.warp(READY_AT);
        vm.prank(address(0xA11CE)); // anyone can execute
        endowmentTimelock.execute(SAFE, 0, execData, bytes32(0), SALT);

        assertTrue(endowmentTimelock.isOperationDone(OPERATION_ID), "done");
        assertEq(safeBefore - usdc.balanceOf(SAFE), AMOUNT, "Endowment sent 500,000 USDC");
        assertEq(usdc.balanceOf(RECIPIENT) - recipientBefore, AMOUNT, "recipient got 500,000 USDC");
        assertEq(usdc.allowance(SAFE, RECIPIENT), 0, "no allowance left");
        assertEq(SAFE.balance, ethBefore, "ETH unchanged");
        assertEq(ISafeNonce(SAFE).nonce(), nonceBefore + 1, "one Safe tx");
        _assertControl();

        vm.expectRevert(bytes("TimelockController: operation is not ready"));
        endowmentTimelock.execute(SAFE, 0, execData, bytes32(0), SALT);
    }

    /// @notice The Security Council can cancel the pending operation.
    function test_securityCouncilCanVeto() public {
        _forkPending();
        vm.prank(SECURITY_COUNCIL_SAFE);
        ISecurityCouncil(SECURITY_COUNCIL_VETO).veto(OPERATION_ID);
        assertFalse(endowmentTimelock.isOperation(OPERATION_ID), "cancelled");

        bytes memory execData = _generateCallData();
        vm.warp(READY_AT);
        vm.expectRevert(bytes("TimelockController: operation is not ready"));
        endowmentTimelock.execute(SAFE, 0, execData, bytes32(0), SALT);
    }

    function _generateCallData() internal pure returns (bytes memory execData) {
        (, execData) = _buildSafeExecCalldata(
            SAFE, address(usdc), abi.encodeCall(IERC20.transfer, (RECIPIENT, AMOUNT)), ENDOWMENT_TIMELOCK
        );
    }

    function _forkPending() internal {
        vm.createSelectFork({ blockNumber: REVIEW_BLOCK, urlOrAlias: "mainnet" });
        assertEq(
            endowmentTimelock.hashOperation(SAFE, 0, _generateCallData(), bytes32(0), SALT),
            OPERATION_ID,
            "derived operation id"
        );
        assertTrue(endowmentTimelock.isOperationPending(OPERATION_ID), "pending on chain");
        assertEq(endowmentTimelock.getTimestamp(OPERATION_ID), READY_AT, "ready at");
    }

    function _assertControl() internal view {
        address[] memory owners = ISafe(SAFE).getOwners();
        assertEq(owners.length, 1, "Safe owner count");
        assertEq(owners[0], ENDOWMENT_TIMELOCK, "Safe owner");
        assertEq(ISafe(SAFE).getThreshold(), 1, "Safe threshold");
        assertEq(endowmentTimelock.getMinDelay(), 9 days, "timelock delay");
        assertTrue(endowmentTimelock.hasRole(endowmentTimelock.PROPOSER_ROLE(), FOUNDATION), "Foundation proposes");
        assertTrue(endowmentTimelock.hasRole(endowmentTimelock.EXECUTOR_ROLE(), address(0)), "anyone executes");
    }
}
