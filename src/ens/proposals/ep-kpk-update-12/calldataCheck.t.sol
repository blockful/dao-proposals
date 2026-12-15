// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Test } from "@forge-std/src/Test.sol";
import { IERC20 } from "@forge-std/src/interfaces/IERC20.sol";

import { ENSConstants } from "@ens/Constants.sol";
import { MultiSendHelper } from "@ens/helpers/MultiSendHelper.sol";
import { ZodiacRolesHelper } from "@ens/helpers/ZodiacRolesHelper.sol";
import { ICowSwapOrderSigner } from "@ens/interfaces/ICowSwapOrderSigner.sol";
import { ITimelock } from "@ens/interfaces/ITimelock.sol";
import { IZodiacRoles } from "@ens/interfaces/IZodiacRoles.sol";

interface IRolesAdmin {
    struct ConditionFlat {
        uint8 parent;
        uint8 paramType;
        uint8 operator;
        bytes compValue;
    }

    function scopeTarget(bytes32 roleKey, address targetAddress) external;
    function revokeTarget(bytes32 roleKey, address targetAddress) external;
    function revokeFunction(bytes32 roleKey, address targetAddress, bytes4 selector) external;
    function scopeFunction(
        bytes32 roleKey,
        address targetAddress,
        bytes4 selector,
        ConditionFlat[] memory conditions,
        uint8 options
    )
        external;
}

interface ISafeExec {
    function execTransaction(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        bytes memory signatures
    )
        external
        payable
        returns (bool);
    function nonce() external view returns (uint256);
}

interface IMultiSendCallOnly {
    function multiSend(bytes memory transactions) external payable;
}

interface IPoster {
    function post(string calldata content, string calldata tag) external;
}

interface IComet {
    function supply(address asset, uint256 amount) external;
    function supplyTo(address dst, address asset, uint256 amount) external;
    function withdraw(address asset, uint256 amount) external;
    function withdrawTo(address to, address asset, uint256 amount) external;
    function balanceOf(address account) external view returns (uint256);
    function baseToken() external view returns (address);
    function governor() external view returns (address);
}

interface ICometRewards {
    function claim(address comet, address src, bool shouldAccrue) external;
}

interface IPendleMarket {
    function readTokens() external view returns (address sy, address pt, address yt);
    function expiry() external view returns (uint256);
}

interface IPendleRouterV4 {
    struct SwapData {
        uint8 swapType;
        address extRouter;
        bytes extCalldata;
        bool needScale;
    }

    struct TokenInput {
        address tokenIn;
        uint256 netTokenIn;
        address tokenMintSy;
        address pendleSwap;
        SwapData swapData;
    }

    struct TokenOutput {
        address tokenOut;
        uint256 minTokenOut;
        address tokenRedeemSy;
        address pendleSwap;
        SwapData swapData;
    }

    struct ApproxParams {
        uint256 guessMin;
        uint256 guessMax;
        uint256 guessOffchain;
        uint256 maxIteration;
        uint256 eps;
    }

    struct Order {
        uint256 salt;
        uint256 expiry;
        uint256 nonce;
        uint8 orderType;
        address token;
        address YT;
        address maker;
        address receiver;
        uint256 makingAmount;
        uint256 lnImpliedRate;
        uint256 failSafeRate;
        bytes permit;
    }

    struct FillOrderParams {
        Order order;
        bytes signature;
        uint256 makingAmount;
    }

    struct LimitOrderData {
        address limitRouter;
        uint256 epsSkipMarket;
        FillOrderParams[] normalFills;
        FillOrderParams[] flashFills;
        bytes optData;
    }

    function swapExactTokenForPt(
        address receiver,
        address market,
        uint256 minPtOut,
        ApproxParams calldata guessPtOut,
        TokenInput calldata input,
        LimitOrderData calldata limit
    )
        external
        payable
        returns (uint256, uint256, uint256);

    function swapExactPtForToken(
        address receiver,
        address market,
        uint256 exactPtIn,
        TokenOutput calldata output,
        LimitOrderData calldata limit
    )
        external
        returns (uint256, uint256, uint256);

    function redeemPyToToken(
        address receiver,
        address YT,
        uint256 netPyIn,
        TokenOutput calldata output
    )
        external
        returns (uint256, uint256);
}

/**
 * @title Endowment permissions to kpk: Update #12
 * @notice kpk sent the payload to blockful on 4 Dec 2026 (Telegram, "blockful <> kpk"), before
 *         proposing it on the Foundation Safe. schedule.json is kpk's file
 *         A2_ensPermissionsUpdate12_schedule_foundation-safe.json, unchanged (sha256 ef62725bf9a6d481...).
 *
 * The Foundation Safe schedules one Endowment Safe transaction on the EndowmentTimelock (9 days).
 * It delegatecalls MultiSendCallOnly 1.4.1 with 21 calls: 20 on the Roles Modifier (role MANAGER)
 * and 1 annotation on the Poster. The test:
 *   1. checks every layer of kpk's file and rebuilds the 12 new or revoked permissions here;
 *   2. checks the 8 changed permissions by target, selector and options (the condition diff
 *      against the on-chain state is in the PR description);
 *   3. runs the schedule and the execution on a fork;
 *   4. checks what the MANAGER role can and cannot do afterwards, and runs a real
 *      supply and withdraw cycle on the new Compound market.
 */
contract Proposal_ENS_KPK_Update_12_Test is Test, MultiSendHelper, ZodiacRolesHelper {
    string private constant SCHEDULE_JSON = "src/ens/proposals/ep-kpk-update-12/schedule.json";

    // ─── Endowment
    address private constant SAFE = ENSConstants.ENDOWMENT_SAFE;
    address private constant ROLES = 0xa23BEBFD3628D6Dd7B0638c147db11d9B6FaBD59;
    address private constant POD = ENSConstants.KARPATKEY;
    address private constant ENDOWMENT_TIMELOCK = 0x0bcC3dA6aD796F59288C0961602675E88A2B406C;
    address private constant FOUNDATION = 0x9C7dB6B1085ec4D07f75c0BD91AD3FcD368fA19E;
    address private constant MULTI_SEND_CALL_ONLY_V141 = 0x9641d764fc13c8B624c04430C7356C1C7C8102e2;
    address private constant POSTER = 0x000000000000cd17345801aa8147b8D3950260FF;
    bytes32 private constant SALT = "ENS-KPK-PERMISSIONS-UPDATE-12";

    // ─── Tokens
    address private constant USDC = ENSConstants.USDC;
    address private constant USDT = ENSConstants.USDT;
    address private constant WETH = ENSConstants.WETH;
    address private constant USDG = 0xe343167631d89B6Ffc58B88d6b7fB0228795491D;
    address private constant PYUSD = 0x6c3ea9036406852006290770BEdFcAbA0e23A0e8;
    address private constant RLUSD = 0x8292Bb45bf1Ee4d140127049757C2E0fF06317eD;
    address private constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;
    address private constant GHO = 0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f;
    address private constant SUSDS = 0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD;

    // ─── Compound v3
    address private constant CI_USDC = 0x207158a267CBD2598BB3d611D8CBdEE2709F2F8C; // Compound Institutional USDC
    address private constant CI_USDG = 0xe58fC3D0ECcB7dE485CD1F477427b680c96436d0; // Compound Institutional USDG
    address private constant C_USDC = 0xc3d688B66703497DAA19211EEdff47f25384cdc3; // Compound USDC (existing)
    address private constant COMET_REWARDS = 0x1B0e765F6224C21223AeA2af16c1C46E38885a40;
    address private constant COMPOUND_TIMELOCK = 0x6d903f6003cca6255D85CcA4D3B5E5146dC33925;
    address private constant INSTITUTIONAL_GOVERNOR = 0x4f05f11CA5dE8946958d58AD765f16755f23b113; // Safe 3/4

    // ─── CoW
    address private constant COW_SIGNER = 0x23dA9AdE38E4477b23770DeD512fD37b12381FAB;
    address private constant GPV2_VAULT_RELAYER = 0xC92E8bdf79f0507f65a392b0ab4667716BFE0110;

    // ─── Pendle
    address private constant PENDLE_ROUTER_V4 = 0x888888888889758F76e7103c6CbF23ABbF58F946;
    address private constant MARKET_MAY = 0x50D24456eD009A1461A159A2B4dcD12aDfE6A60b;
    address private constant PT_MAY = 0x49080d5e26227B5c98e0662A7498A9Dd60c56b06;
    address private constant YT_MAY = 0xC2de924D686Ff2D69a14c85aECB81A33240B7e23;
    address private constant MARKET_NOV = 0x9C560eBaF78e596cbcC27411d633a74D628dd7dC;
    address private constant PT_NOV = 0xdC169AbE56461A2E0c034Da431Ac2a3ebf596094;
    address private constant YT_NOV = 0xC7B8551C6B286Ce0b44952320e940Bd3Dee58A09;

    // ─── Zodiac condition encoding
    uint8 private constant PARAM_CALLDATA = 5;
    uint8 private constant PARAM_STATIC = 1;
    uint8 private constant PARAM_NONE = 0;
    uint8 private constant OPERATOR_MATCHES = 5;
    uint8 private constant OPERATOR_OR = 2;
    uint8 private constant OPERATOR_EQUAL_TO = 16;
    uint8 private constant OPTIONS_NONE = 0;
    uint8 private constant OPTIONS_DELEGATECALL = 2;

    ITimelock private constant endowmentTimelock = ITimelock(payable(ENDOWMENT_TIMELOCK));

    struct Call {
        uint8 operation;
        address to;
        uint256 value;
        bytes data;
    }

    function setUp() public {
        vm.createSelectFork({ blockNumber: 26_577_800, urlOrAlias: "mainnet" });
    }

    function test_proposal() public {
        _beforeProposal();
        bytes memory execData = _checkPayload();
        _executeViaEndowmentTimelock(execData);
        _afterExecution();
    }

    /// @notice Real supply and withdraw cycle on the new USDC market, through the MANAGER role.
    function test_supplyAndWithdrawCiUSDC() public {
        _executeViaEndowmentTimelock(_checkPayload());
        uint256 amount = 1000e6;
        uint256 usdcBefore = IERC20(USDC).balanceOf(SAFE);

        _exec(USDC, abi.encodeCall(IERC20.approve, (CI_USDC, amount)));
        _exec(CI_USDC, abi.encodeCall(IComet.supply, (USDC, amount)));
        assertApproxEqAbs(IComet(CI_USDC).balanceOf(SAFE), amount, 1, "supplied");
        assertEq(IERC20(USDC).balanceOf(SAFE), usdcBefore - amount, "USDC left the Safe");

        _exec(CI_USDC, abi.encodeCall(IComet.withdraw, (USDC, type(uint256).max)));
        assertEq(IComet(CI_USDC).balanceOf(SAFE), 0, "withdrawn");
        assertApproxEqAbs(IERC20(USDC).balanceOf(SAFE), usdcBefore, 1, "USDC back in the Safe");
    }

    /// @notice Real supply and withdraw cycle on the new USDG market, through the MANAGER role.
    function test_supplyAndWithdrawCiUSDG() public {
        _executeViaEndowmentTimelock(_checkPayload());
        uint256 amount = 1000e6;
        deal(USDG, SAFE, amount);

        _exec(USDG, abi.encodeCall(IERC20.approve, (CI_USDG, amount)));
        _exec(CI_USDG, abi.encodeCall(IComet.supply, (USDG, amount)));
        assertApproxEqAbs(IComet(CI_USDG).balanceOf(SAFE), amount, 1, "supplied");

        _exec(CI_USDG, abi.encodeCall(IComet.withdraw, (USDG, type(uint256).max)));
        assertEq(IComet(CI_USDG).balanceOf(SAFE), 0, "withdrawn");
        assertApproxEqAbs(IERC20(USDG).balanceOf(SAFE), amount, 1, "USDG back in the Safe");
    }

    // ─── Before
    // ───────────────────────────────────────────────────

    function _beforeProposal() internal {
        // The timelock owns the Safe, the Foundation can propose, the Modifier is the one kpk changes
        assertTrue(endowmentTimelock.hasRole(endowmentTimelock.PROPOSER_ROLE(), FOUNDATION), "Foundation proposer");
        assertEq(endowmentTimelock.getMinDelay(), 9 days, "9-day delay");

        // The new markets are what kpk says they are
        assertEq(IComet(CI_USDC).baseToken(), USDC, "ciUSDCv3 base token");
        assertEq(IComet(CI_USDG).baseToken(), USDG, "ciUSDGv3 base token");
        // Note for the review: not governed by the Compound Timelock, unlike cUSDCv3
        assertEq(IComet(C_USDC).governor(), COMPOUND_TIMELOCK, "cUSDCv3 governor");
        assertEq(IComet(CI_USDC).governor(), INSTITUTIONAL_GOVERNOR, "ciUSDCv3 governor");
        assertEq(IComet(CI_USDG).governor(), INSTITUTIONAL_GOVERNOR, "ciUSDGv3 governor");

        (, address pt, address yt) = IPendleMarket(MARKET_MAY).readTokens();
        assertEq(pt, PT_MAY, "May market PT");
        assertEq(yt, YT_MAY, "May market YT");
        assertEq(IPendleMarket(MARKET_MAY).expiry(), 1_811_376_000, "27 May 2027");
        (, pt, yt) = IPendleMarket(MARKET_NOV).readTokens();
        assertEq(pt, PT_NOV, "Nov market PT");
        assertEq(yt, YT_NOV, "Nov market YT");
        assertLt(IPendleMarket(MARKET_NOV).expiry(), block.timestamp, "Nov market matured");

        // Nothing left in the matured position
        assertEq(IERC20(PT_NOV).balanceOf(SAFE), 0, "no PT Nov");
        assertEq(IERC20(YT_NOV).balanceOf(SAFE), 0, "no YT Nov");

        // Today: new targets closed, Nov PT approval open
        _blocked(CI_USDC, abi.encodeCall(IComet.supply, (USDC, 1)), IZodiacRoles.Status.TargetAddressNotAllowed);
        _blocked(USDG, _approve(CI_USDG), IZodiacRoles.Status.TargetAddressNotAllowed);
        _blocked(PT_MAY, _approve(PENDLE_ROUTER_V4), IZodiacRoles.Status.TargetAddressNotAllowed);
        _allowed(PT_NOV, _approve(PENDLE_ROUTER_V4));
        _blocked(PYUSD, _approve(GPV2_VAULT_RELAYER), IZodiacRoles.Status.ParameterNotAllowed);
    }

    // ─── Payload
    // ──────────────────────────────────────────────────

    function _checkPayload() internal returns (bytes memory execData) {
        string memory json = vm.readFile(SCHEDULE_JSON);
        assertEq(vm.parseJsonUint(json, ".chainId"), 1, "chain");
        assertEq(vm.parseJsonAddress(json, ".meta.createdFromSafeAddress"), FOUNDATION, "Foundation Safe batch");
        assertFalse(vm.keyExistsJson(json, ".transactions[1]"), "one transaction");
        assertEq(vm.parseJsonAddress(json, ".transactions[0].to"), ENDOWMENT_TIMELOCK, "to the timelock");
        assertEq(vm.parseJsonUint(json, ".transactions[0].value"), 0, "no ETH");
        bytes memory scheduleCall = vm.parseJsonBytes(json, ".transactions[0].data");

        // Layer 1: EndowmentTimelock.schedule
        address target;
        uint256 value;
        bytes32 predecessor;
        bytes32 salt;
        uint256 delay;
        (target, value, execData, predecessor, salt, delay) = this.decodeSchedule(scheduleCall);
        assertEq(target, SAFE, "schedule target");
        assertEq(value, 0, "schedule value");
        assertEq(predecessor, bytes32(0), "no predecessor");
        assertEq(salt, SALT, "salt");
        assertEq(delay, 9 days, "delay");

        // kpk's one-pager: timelock id 0x608d18d4...6455a791
        bytes32 id = endowmentTimelock.hashOperation(SAFE, 0, execData, bytes32(0), SALT);
        assertEq(uint256(id) >> 224, 0x608d18d4, "timelock id prefix");
        assertEq(uint32(uint256(id)), 0x6455a791, "timelock id suffix");

        // Layer 2: Endowment Safe execTransaction, delegatecall to MultiSendCallOnly 1.4.1, signed by the timelock
        bytes memory multiSendData = this.decodeExec(execData);

        // Layer 3: the 21 calls
        Call[] memory calls = _unpack(this.decodeMultiSend(multiSendData));
        assertEq(calls.length, 21, "21 calls");
        for (uint256 i; i < calls.length; i++) {
            assertEq(calls[i].operation, 0, "plain call");
            assertEq(calls[i].value, 0, "no ETH");
            assertEq(calls[i].to, i == 20 ? POSTER : ROLES, "target");
        }

        // Revoked: the matured Nov PT
        assertEq(calls[0].data, abi.encodeCall(IRolesAdmin.revokeTarget, (MANAGER_ROLE, PT_NOV)), "#1");
        assertEq(
            calls[1].data,
            abi.encodeCall(IRolesAdmin.revokeFunction, (MANAGER_ROLE, PT_NOV, IERC20.approve.selector)),
            "#2"
        );

        // Changed: same target, selector and options; the conditions diff is in the PR description
        _assertScope(calls[2].data, USDC, IERC20.approve.selector, OPTIONS_NONE, "#3 USDC approve");
        _assertScope(calls[3].data, COMET_REWARDS, ICometRewards.claim.selector, OPTIONS_NONE, "#4 rewards claim");
        _assertScope(calls[4].data, COW_SIGNER, ICowSwapOrderSigner.signOrder.selector, OPTIONS_DELEGATECALL, "#5");
        _assertScope(calls[5].data, PYUSD, IERC20.approve.selector, OPTIONS_NONE, "#6 PYUSD approve");
        _assertScope(calls[6].data, RLUSD, IERC20.approve.selector, OPTIONS_NONE, "#7 RLUSD approve");
        _assertScope(calls[7].data, PENDLE_ROUTER_V4, IPendleRouterV4.swapExactTokenForPt.selector, OPTIONS_NONE, "#8");
        _assertScope(calls[8].data, PENDLE_ROUTER_V4, IPendleRouterV4.swapExactPtForToken.selector, OPTIONS_NONE, "#9");
        _assertScope(calls[9].data, PENDLE_ROUTER_V4, IPendleRouterV4.redeemPyToToken.selector, OPTIONS_NONE, "#10");

        // New: rebuilt here from the request
        assertEq(calls[10].data, _scopeTarget(CI_USDC), "#11");
        assertEq(calls[11].data, _onlyFirstArg(CI_USDC, IComet.supply.selector, USDC), "#12");
        assertEq(calls[12].data, _onlyFirstArg(CI_USDC, IComet.withdraw.selector, USDC), "#13");
        assertEq(calls[13].data, _scopeTarget(USDG), "#14");
        assertEq(calls[14].data, _approveTo(USDG, GPV2_VAULT_RELAYER, CI_USDG), "#15");
        assertEq(calls[15].data, _scopeTarget(CI_USDG), "#16");
        assertEq(calls[16].data, _onlyFirstArg(CI_USDG, IComet.supply.selector, USDG), "#17");
        assertEq(calls[17].data, _onlyFirstArg(CI_USDG, IComet.withdraw.selector, USDG), "#18");
        assertEq(calls[18].data, _scopeTarget(PT_MAY), "#19");
        assertEq(calls[19].data, _onlyFirstArg(PT_MAY, IERC20.approve.selector, PENDLE_ROUTER_V4), "#20");

        // Annotation only: no permission effect
        assertEq(bytes4(calls[20].data), IPoster.post.selector, "#21 Poster.post");
    }

    // ─── Execution
    // ────────────────────────────────────────────────

    function _executeViaEndowmentTimelock(bytes memory execData) internal {
        uint256 nonceBefore = ISafeExec(SAFE).nonce();

        vm.prank(FOUNDATION);
        endowmentTimelock.schedule(SAFE, 0, execData, bytes32(0), SALT, 9 days);

        vm.warp(block.timestamp + 9 days - 1);
        vm.expectRevert(bytes("TimelockController: operation is not ready"));
        endowmentTimelock.execute(SAFE, 0, execData, bytes32(0), SALT);

        vm.warp(block.timestamp + 1);
        vm.prank(address(0xA11CE)); // anyone can execute
        endowmentTimelock.execute(SAFE, 0, execData, bytes32(0), SALT);
        assertEq(ISafeExec(SAFE).nonce(), nonceBefore + 1, "one Safe transaction");
    }

    // ─── After
    // ────────────────────────────────────────────────────

    function _afterExecution() internal {
        // Compound institutional markets: base asset only, no supplyTo/withdrawTo
        _allowed(USDC, _approve(CI_USDC));
        _allowed(CI_USDC, abi.encodeCall(IComet.supply, (USDC, 1)));
        _allowed(CI_USDC, abi.encodeCall(IComet.withdraw, (USDC, 1)));
        _blocked(CI_USDC, abi.encodeCall(IComet.supply, (USDG, 1)), IZodiacRoles.Status.ParameterNotAllowed);
        _blockedFunction(CI_USDC, abi.encodeCall(IComet.supplyTo, (address(0xdead), USDC, 1)));
        _blockedFunction(CI_USDC, abi.encodeCall(IComet.withdrawTo, (address(0xdead), USDC, 1)));
        _allowed(USDG, _approve(CI_USDG));
        _allowed(USDG, _approve(GPV2_VAULT_RELAYER));
        _blocked(USDG, _approve(address(0xdead)), IZodiacRoles.Status.OrViolation);
        _blockedFunction(USDG, abi.encodeCall(IERC20.transfer, (address(0xdead), 1)));
        _blocked(USDC, _approve(CI_USDG), IZodiacRoles.Status.OrViolation);
        _allowed(CI_USDG, abi.encodeCall(IComet.supply, (USDG, 1)));
        _allowed(CI_USDG, abi.encodeCall(IComet.withdraw, (USDG, 1)));
        _blocked(CI_USDG, abi.encodeCall(IComet.supply, (USDC, 1)), IZodiacRoles.Status.ParameterNotAllowed);

        // CometRewards: new markets, src = the Safe
        _allowed(COMET_REWARDS, abi.encodeCall(ICometRewards.claim, (CI_USDC, SAFE, true)));
        _allowed(COMET_REWARDS, abi.encodeCall(ICometRewards.claim, (CI_USDG, SAFE, true)));
        _blocked(
            COMET_REWARDS,
            abi.encodeCall(ICometRewards.claim, (CI_USDC, address(0xdead), true)),
            IZodiacRoles.Status.ParameterNotAllowed
        );

        // CoW: approvals and the two new routes, receiver = the Safe, fee 0
        _allowed(PYUSD, _approve(GPV2_VAULT_RELAYER));
        _allowed(RLUSD, _approve(GPV2_VAULT_RELAYER));
        _allowedDelegate(COW_SIGNER, _signOrder(USDC, USDG, SAFE, 0));
        _allowedDelegate(COW_SIGNER, _signOrder(USDG, USDC, SAFE, 0));
        _allowedDelegate(COW_SIGNER, _signOrder(PYUSD, RLUSD, SAFE, 0));
        _allowedDelegate(COW_SIGNER, _signOrder(GHO, PYUSD, SAFE, 0));
        _allowedDelegate(COW_SIGNER, _signOrder(WETH, USDC, SAFE, 0)); // existing route
        _blockedDelegate(COW_SIGNER, _signOrder(USDG, WETH, SAFE, 0), IZodiacRoles.Status.OrViolation);
        _blockedDelegate(COW_SIGNER, _signOrder(RLUSD, WETH, SAFE, 0), IZodiacRoles.Status.OrViolation);
        _blockedDelegate(COW_SIGNER, _signOrder(USDC, USDG, address(0xdead), 0), IZodiacRoles.Status.OrViolation);
        _blockedDelegate(COW_SIGNER, _signOrder(USDC, USDG, SAFE, 1), IZodiacRoles.Status.ParameterGreaterThanAllowed);
        _blockedDelegate(COW_SIGNER, _signOrder(WETH, USDC, SAFE, 1), IZodiacRoles.Status.ParameterGreaterThanAllowed);

        // Pendle: May market in, Nov market out
        _allowed(PT_MAY, _approve(PENDLE_ROUTER_V4));
        _blocked(PT_MAY, _approve(address(0xdead)), IZodiacRoles.Status.ParameterNotAllowed);
        _blocked(PT_NOV, _approve(PENDLE_ROUTER_V4), IZodiacRoles.Status.TargetAddressNotAllowed);
        _allowed(PENDLE_ROUTER_V4, _pendleBuyPt(MARKET_MAY, SAFE));
        _allowed(PENDLE_ROUTER_V4, _pendleSellPt(MARKET_MAY, SAFE));
        _allowed(PENDLE_ROUTER_V4, _pendleRedeem(YT_MAY, SAFE));
        _blocked(PENDLE_ROUTER_V4, _pendleBuyPt(MARKET_NOV, SAFE), IZodiacRoles.Status.ParameterNotAllowed);
        _blocked(PENDLE_ROUTER_V4, _pendleSellPt(MARKET_NOV, SAFE), IZodiacRoles.Status.ParameterNotAllowed);
        _blocked(PENDLE_ROUTER_V4, _pendleRedeem(YT_NOV, SAFE), IZodiacRoles.Status.ParameterNotAllowed);
        _blocked(PENDLE_ROUTER_V4, _pendleBuyPt(MARKET_MAY, address(0xdead)), IZodiacRoles.Status.ParameterNotAllowed);

        // Unchanged permissions keep working
        _allowed(USDC, _approve(C_USDC));
        _allowed(USDC, _approve(GPV2_VAULT_RELAYER));
        _blocked(address(0xdead), "", IZodiacRoles.Status.TargetAddressNotAllowed);
    }

    // ─── Decoding (external so calldata slicing works)
    // ────────────────────────────────────────────────────

    function decodeSchedule(bytes calldata data)
        external
        pure
        returns (address, uint256, bytes memory, bytes32, bytes32, uint256)
    {
        require(bytes4(data[:4]) == ITimelock.schedule.selector, "not schedule");
        return abi.decode(data[4:], (address, uint256, bytes, bytes32, bytes32, uint256));
    }

    function decodeExec(bytes calldata data) external view returns (bytes memory) {
        require(bytes4(data[:4]) == ISafeExec.execTransaction.selector, "not execTransaction");
        (
            address to,
            uint256 value,
            bytes memory inner,
            uint8 operation,
            uint256 safeTxGas,
            uint256 baseGas,
            uint256 gasPrice,
            address gasToken,
            address refundReceiver,
            bytes memory signatures
        ) = abi.decode(data[4:], (address, uint256, bytes, uint8, uint256, uint256, uint256, address, address, bytes));
        assertEq(to, MULTI_SEND_CALL_ONLY_V141, "MultiSendCallOnly 1.4.1");
        assertEq(value, 0, "exec value");
        assertEq(operation, 1, "delegatecall");
        assertEq(safeTxGas + baseGas + gasPrice, 0, "no gas refund");
        assertEq(gasToken, address(0), "gas token");
        assertEq(refundReceiver, address(0), "refund receiver");
        assertEq(signatures, _buildPreApprovedSignature(ENDOWMENT_TIMELOCK), "pre-validated by the timelock");
        return inner;
    }

    function decodeMultiSend(bytes calldata data) external pure returns (bytes memory) {
        require(bytes4(data[:4]) == IMultiSendCallOnly.multiSend.selector, "not multiSend");
        return abi.decode(data[4:], (bytes));
    }

    function _unpack(bytes memory packed) internal pure returns (Call[] memory calls) {
        Call[] memory buffer = new Call[](64);
        uint256 n;
        uint256 i;
        while (i < packed.length) {
            uint8 operation = uint8(packed[i]);
            address to;
            uint256 value;
            uint256 length;
            assembly {
                let p := add(add(packed, 0x20), i)
                to := shr(96, mload(add(p, 1)))
                value := mload(add(p, 21))
                length := mload(add(p, 53))
            }
            bytes memory data = new bytes(length);
            for (uint256 j; j < length; j++) {
                data[j] = packed[i + 85 + j];
            }
            buffer[n++] = Call(operation, to, value, data);
            i += 85 + length;
        }
        calls = new Call[](n);
        for (uint256 k; k < n; k++) {
            calls[k] = buffer[k];
        }
    }

    function decodeScope(bytes calldata data)
        external
        pure
        returns (bytes32, address, bytes4, IRolesAdmin.ConditionFlat[] memory, uint8)
    {
        require(bytes4(data[:4]) == IRolesAdmin.scopeFunction.selector, "not scopeFunction");
        return abi.decode(data[4:], (bytes32, address, bytes4, IRolesAdmin.ConditionFlat[], uint8));
    }

    function _assertScope(
        bytes memory data,
        address target,
        bytes4 selector,
        uint8 options,
        string memory label
    )
        internal
        view
    {
        (bytes32 role, address t, bytes4 s,, uint8 o) = this.decodeScope(data);
        assertEq(role, MANAGER_ROLE, label);
        assertEq(t, target, label);
        assertEq(s, selector, label);
        assertEq(o, options, label);
    }

    // ─── Expected permissions
    // ──────────────────────────────────────────────────

    function _scopeTarget(address target) internal pure returns (bytes memory) {
        return abi.encodeCall(IRolesAdmin.scopeTarget, (MANAGER_ROLE, target));
    }

    /// @dev First argument equal to `value`, other arguments free
    function _onlyFirstArg(address target, bytes4 selector, address value) internal pure returns (bytes memory) {
        IRolesAdmin.ConditionFlat[] memory c = new IRolesAdmin.ConditionFlat[](2);
        c[0] = IRolesAdmin.ConditionFlat(0, PARAM_CALLDATA, OPERATOR_MATCHES, "");
        c[1] = IRolesAdmin.ConditionFlat(0, PARAM_STATIC, OPERATOR_EQUAL_TO, abi.encode(value));
        return abi.encodeCall(IRolesAdmin.scopeFunction, (MANAGER_ROLE, target, selector, c, OPTIONS_NONE));
    }

    /// @dev approve(spender in {a, b}, any amount)
    function _approveTo(address token, address a, address b) internal pure returns (bytes memory) {
        IRolesAdmin.ConditionFlat[] memory c = new IRolesAdmin.ConditionFlat[](4);
        c[0] = IRolesAdmin.ConditionFlat(0, PARAM_CALLDATA, OPERATOR_MATCHES, "");
        c[1] = IRolesAdmin.ConditionFlat(0, PARAM_NONE, OPERATOR_OR, "");
        c[2] = IRolesAdmin.ConditionFlat(1, PARAM_STATIC, OPERATOR_EQUAL_TO, abi.encode(a));
        c[3] = IRolesAdmin.ConditionFlat(1, PARAM_STATIC, OPERATOR_EQUAL_TO, abi.encode(b));
        return
            abi.encodeCall(IRolesAdmin.scopeFunction, (MANAGER_ROLE, token, IERC20.approve.selector, c, OPTIONS_NONE));
    }

    // ─── Role helpers
    // ──────────────────────────────────────────────────

    function _exec(address to, bytes memory data) internal {
        vm.prank(POD);
        IZodiacRoles(ROLES).execTransactionWithRole(to, 0, data, IZodiacRoles.Operation.Call, MANAGER_ROLE, true);
    }

    function _allowed(address to, bytes memory data) internal {
        uint256 snapshot = vm.snapshotState();
        vm.prank(POD);
        IZodiacRoles(ROLES).execTransactionWithRole(to, 0, data, IZodiacRoles.Operation.Call, MANAGER_ROLE, false);
        vm.revertToState(snapshot);
    }

    function _blocked(address to, bytes memory data, IZodiacRoles.Status status) internal {
        vm.prank(POD);
        _expectConditionViolation(status);
        IZodiacRoles(ROLES).execTransactionWithRole(to, 0, data, IZodiacRoles.Operation.Call, MANAGER_ROLE, false);
    }

    function _blockedFunction(address to, bytes memory data) internal {
        vm.prank(POD);
        vm.expectRevert(
            abi.encodeWithSelector(
                IZodiacRoles.ConditionViolation.selector, IZodiacRoles.Status.FunctionNotAllowed, bytes32(bytes4(data))
            )
        );
        IZodiacRoles(ROLES).execTransactionWithRole(to, 0, data, IZodiacRoles.Operation.Call, MANAGER_ROLE, false);
    }

    function _allowedDelegate(address to, bytes memory data) internal {
        uint256 snapshot = vm.snapshotState();
        vm.prank(POD);
        IZodiacRoles(ROLES)
            .execTransactionWithRole(to, 0, data, IZodiacRoles.Operation.DelegateCall, MANAGER_ROLE, false);
        vm.revertToState(snapshot);
    }

    function _blockedDelegate(address to, bytes memory data, IZodiacRoles.Status status) internal {
        vm.prank(POD);
        _expectConditionViolation(status);
        IZodiacRoles(ROLES)
            .execTransactionWithRole(to, 0, data, IZodiacRoles.Operation.DelegateCall, MANAGER_ROLE, false);
    }

    function _approve(address spender) internal pure returns (bytes memory) {
        return abi.encodeCall(IERC20.approve, (spender, 1));
    }

    function _signOrder(
        address sell,
        address buy,
        address receiver,
        uint256 feeBps
    )
        internal
        pure
        returns (bytes memory)
    {
        ICowSwapOrderSigner.Data memory order = ICowSwapOrderSigner.Data({
            sellToken: IERC20(sell),
            buyToken: IERC20(buy),
            receiver: receiver,
            sellAmount: 0,
            buyAmount: 0,
            validTo: 0,
            appData: bytes32(0),
            feeAmount: 0,
            kind: bytes32(0),
            partiallyFillable: false,
            sellTokenBalance: bytes32(0),
            buyTokenBalance: bytes32(0)
        });
        return abi.encodeCall(ICowSwapOrderSigner.signOrder, (order, 0, feeBps));
    }

    function _pendleBuyPt(address market, address receiver) internal pure returns (bytes memory) {
        IPendleRouterV4.TokenInput memory input = IPendleRouterV4.TokenInput({
            tokenIn: SUSDS, netTokenIn: 1, tokenMintSy: SUSDS, pendleSwap: address(0), swapData: _noSwap()
        });
        IPendleRouterV4.ApproxParams memory guess;
        return abi.encodeCall(IPendleRouterV4.swapExactTokenForPt, (receiver, market, 0, guess, input, _noLimitOrder()));
    }

    function _pendleSellPt(address market, address receiver) internal pure returns (bytes memory) {
        return abi.encodeCall(IPendleRouterV4.swapExactPtForToken, (receiver, market, 1, _toSusds(), _noLimitOrder()));
    }

    function _pendleRedeem(address yt, address receiver) internal pure returns (bytes memory) {
        return abi.encodeCall(IPendleRouterV4.redeemPyToToken, (receiver, yt, 1, _toSusds()));
    }

    function _toSusds() internal pure returns (IPendleRouterV4.TokenOutput memory) {
        return IPendleRouterV4.TokenOutput({
            tokenOut: SUSDS, minTokenOut: 0, tokenRedeemSy: SUSDS, pendleSwap: address(0), swapData: _noSwap()
        });
    }

    function _noSwap() internal pure returns (IPendleRouterV4.SwapData memory) {
        return IPendleRouterV4.SwapData({ swapType: 0, extRouter: address(0), extCalldata: "", needScale: false });
    }

    function _noLimitOrder() internal pure returns (IPendleRouterV4.LimitOrderData memory) {
        return IPendleRouterV4.LimitOrderData({
            limitRouter: address(0),
            epsSkipMarket: 0,
            normalFills: new IPendleRouterV4.FillOrderParams[](0),
            flashFills: new IPendleRouterV4.FillOrderParams[](0),
            optData: ""
        });
    }
}
