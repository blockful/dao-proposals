// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Test } from "@forge-std/src/Test.sol";
import { Vm } from "@forge-std/src/Vm.sol";
import { console2 } from "@forge-std/src/console2.sol";
import { IGovernor } from "@uniswap/interfaces/IGovernor.sol";
import { IArbitrumInbox } from "@uniswap/interfaces/IArbitrumInbox.sol";
import {
    ICrossChainAccount,
    ICrossDomainMessenger,
    IFxRoot,
    IUniswapWormholeMessageSender
} from "@uniswap/interfaces/ICrossChainGovernance.sol";

struct L2PoolKey {
    address currency0;
    address currency1;
    uint24 fee;
    int24 tickSpacing;
    address hooks;
}

struct L2WormholeSignature {
    bytes32 r;
    bytes32 s;
    uint8 v;
    uint8 guardianIndex;
}

struct L2WormholeVM {
    uint8 version;
    uint32 timestamp;
    uint32 nonce;
    uint16 emitterChainId;
    bytes32 emitterAddress;
    uint64 sequence;
    uint8 consistencyLevel;
    bytes payload;
    uint32 guardianSetIndex;
    L2WormholeSignature[] signatures;
    bytes32 hash;
}

interface IL2V4FeeAdapter {
    function owner() external view returns (address);
    function feeSetter() external view returns (address);
    function policy() external view returns (address);
    function POOL_MANAGER() external view returns (address);
    function TOKEN_JAR() external view returns (address);
    function poolOverrides(bytes32 poolId) external view returns (uint24);
    function getFee(L2PoolKey memory key) external view returns (uint24);
    function setPolicy(address newPolicy) external;
    function batchTriggerFeeUpdate(L2PoolKey[] calldata keys) external;
}

interface IL2V4FeePolicy {
    function owner() external view returns (address);
    function feeSetter() external view returns (address);
    function defaultFee() external view returns (uint24);
    function rulesets(address hook) external view returns (address);
    function computeFee(L2PoolKey calldata key) external view returns (uint24);
}

interface IL2LegacyV4FeePolicy {
    function computeFee(L2PoolKey calldata key) external view returns (uint24);
    function hookFamilyId(address hook) external view returns (uint8);
    function isHookedNativeMathFeeOn() external view returns (bool);
    function feeBucketsLength() external view returns (uint256);
    function feeBucket(uint256 index) external view returns (uint24, uint24, uint32);
}

interface IL2StaticCurveRuleset {
    function feeBucketsLength() external view returns (uint256);
    function feeBucket(uint256 index) external view returns (uint24, uint24, uint32);
    function getFeeForLpFee(uint24 lpFee) external view returns (uint24);
}

interface IL2AggregatorRuleset {
    function owner() external view returns (address);
    function VOLATILE_PAIR_FEE() external view returns (uint24);
    function STABLE_PAIR_FEE() external view returns (uint24);
    function id(address currency) external view returns (bytes32);
}

interface IL2AggregatorHook {
    function protocolFeeMultiplier() external view returns (uint24);
    function protocolFeeFlags() external view returns (uint256);
}

interface IL2PairHookRuleset {
    function lpFee(L2PoolKey calldata key) external view returns (uint24);
}

interface IL2PoolManager {
    function extsload(bytes32 slot) external view returns (bytes32);
    function protocolFeeController() external view returns (address);
}

interface IL2CrossDomainMessenger {
    function otherMessenger() external view returns (address);
    function successfulMessages(bytes32 versionedHash) external view returns (bool);
    function failedMessages(bytes32 versionedHash) external view returns (bool);
    function xDomainMessageSender() external view returns (address);
}

interface IL2WormholeCore {
    function parseAndVerifyVM(bytes calldata encodedVM)
        external
        view
        returns (L2WormholeVM memory message, bool valid, string memory reason);
    function chainId() external view returns (uint16);
    function getCurrentGuardianSetIndex() external view returns (uint32);
}

interface IL2WormholeReceiver {
    function messageSender() external view returns (bytes32);
    function receiveMessage(bytes calldata whMessage) external payable;
}

interface IL2ArcWormholeReceiver {
    function chainId() external view returns (uint16);
}

interface IL2FxChild {
    function fxRoot() external view returns (address);
    function onStateReceive(uint256 stateId, bytes calldata data) external;
}

interface IL2EthereumProxy {
    function fxChild() external view returns (address);
    function l1Owner() external view returns (address);
}

interface IL2ArbitrumInbox {
    function bridge() external view returns (address);
    function calculateRetryableSubmissionFee(uint256 dataLength, uint256 baseFee) external view returns (uint256);
}

interface IL2WormholeL1Core {
    function messageFee() external view returns (uint256);
}

/// @notice Executes every bridged action of Uniswap Proposal 104 on forks of its seven destination chains.
contract Proposal104DestinationChains is Test {
    uint256 internal constant PROPOSAL_ID = 104;
    uint256 internal constant MAINNET_FORK_BLOCK = 26_601_739;
    uint256 internal constant ARBITRUM_FORK_BLOCK = 532_132_118;
    uint256 internal constant BASE_FORK_BLOCK = 68_693_464;
    uint256 internal constant OPTIMISM_FORK_BLOCK = 160_665_127;
    uint256 internal constant BNB_FORK_BLOCK = 138_582_359;
    uint256 internal constant POLYGON_FORK_BLOCK = 98_815_689;
    uint256 internal constant ROBINHOOD_FORK_BLOCK = 134_931_498;
    uint256 internal constant ARC_FORK_BLOCK = 35_675_870;

    IGovernor internal constant GOVERNOR = IGovernor(0x408ED6354d4973f66138C91495F2f2FCbd8724C3);
    address internal constant TIMELOCK = 0x1a9C8182C09F50C8318d769245beA52c32BE35BC;
    address internal constant ALIASED_TIMELOCK = 0x2BAD8182C09F50c8318d769245beA52C32Be46CD;
    uint160 internal constant ALIAS_OFFSET = uint160(0x1111000000000000000000000000000000001111);

    address internal constant NEW_POLICY = 0xEDC9e34066CbeA0CE9876f7E96E341aB6565Be91;
    address internal constant HOOKLESS_RULESET = 0x69580532C07D3229881B9A5c61fceE9F961f03F2;
    address internal constant AGGREGATOR_RULESET = 0xbcab543AECEF93f88171b9C8B36f8E963fb702a0;
    address internal constant STABLE_PAIR_RULESET = 0xc072f9960D846BF738784A7386FB32B7addAe009;
    address internal constant VOLATILE_PAIR_RULESET = 0x4cc891ae83917C685d0A3FD5626446A7Ef8E8308;
    address internal constant AGGREGATOR_KEY = address(uint160(uint256(keccak256("AGGREGATOR"))));
    address internal constant NATIVE_MATH_KEY = address(1);

    address internal constant ETHEREUM_V4_FEE_ADAPTER = 0x89A5D5bF00a27D55c02951E49078a5C5771051dB;
    address internal constant ETHEREUM_NEW_POLICY = 0xbCe71080bAf207918941f8fE1a50CB43A1F00AcB;
    address internal constant ARBITRUM_INBOX = 0x4Dbd4fc535Ac27206064B68FfCf827b0A60BAB3f;
    address internal constant ROBINHOOD_INBOX = 0x1A07cc4BD17E0118BdB54D70990D2158AbAD7a2D;
    address internal constant BASE_L1_MESSENGER = 0x866E82a600A1414e583f7F13623F1aC5d58b0Afa;
    address internal constant OPTIMISM_L1_MESSENGER = 0x25ace71c97B33Cc4729CF772ae268934F7ab5fA1;
    address internal constant BASE_PORTAL = 0x49048044D57e1C92A77f79988d21Fa8fAF74E97e;
    address internal constant OPTIMISM_PORTAL = 0xbEb5Fc579115071764c7423A4f12eDde41f106Ed;
    address internal constant WORMHOLE_SENDER = 0xf5F4496219F31CDCBa6130B5402873624585615a;
    address internal constant ETHEREUM_WORMHOLE_CORE = 0x98f3c9e6E3fAce36bAAd05FE09d375Ef1464288B;
    address internal constant FX_ROOT = 0xfe5e5D361b2ad62c541bAb87C45a0B9B018389a2;
    address internal constant STATE_SENDER = 0x28e4F3a7f651294B9564800b2D01f35189A5bFbE;

    address internal constant L2_MESSENGER = 0x4200000000000000000000000000000000000007;
    address internal constant BASE_CROSS_CHAIN_ACCOUNT = 0x31FAfd4889FA1269F7a13A66eE0fB458f27D72A9;
    address internal constant OPTIMISM_CROSS_CHAIN_ACCOUNT = 0xa1dD330d602c32622AA270Ea73d078B803Cb3518;
    address internal constant BNB_WORMHOLE_RECEIVER = 0x341c1511141022cf8eE20824Ae0fFA3491F1302b;
    address internal constant ARC_WORMHOLE_RECEIVER = 0xbCA30b5429935205037069cF5b8A165F55d05a75;
    address internal constant BNB_WORMHOLE_CORE = 0x98f3c9e6E3fAce36bAAd05FE09d375Ef1464288B;
    address internal constant ARC_WORMHOLE_CORE = 0xC8aD24fC6063c41cB5C12a8e3851AafC3b3CF027;
    uint16 internal constant BNB_WORMHOLE_CHAIN_ID = 4;
    uint16 internal constant ARC_WORMHOLE_CHAIN_ID = 71;
    address internal constant POLYGON_ETHEREUM_PROXY = 0x8a1B966aC46F42275860f905dbC75EfBfDC12374;
    address internal constant POLYGON_FX_CHILD = 0x8397259c983751DAf40400790063935a11afa28a;
    address internal constant POLYGON_STATE_RECEIVER = 0x0000000000000000000000000000000000001001;
    uint256 internal constant POLYGON_STATE_SYNC_GAS = 5_000_000;

    address internal constant RELAYER = address(0x5EED);
    address internal constant FEE_PUSHER = address(0xFEE5);
    address internal constant UNASSIGNED_HOOK = address(0x20C0);
    bytes32 internal constant POLICY_SLOT = bytes32(uint256(2));

    struct DestChain {
        string name;
        string rpcEnv;
        uint256 forkBlock;
        uint256 chainId;
        address adapter;
        address receiver;
        address oldPolicy;
        address poolManager;
        address tokenJar;
        uint24 aggVolatileFee;
        uint24 aggStableFee;
    }

    struct Retryable {
        address to;
        uint256 l2CallValue;
        uint256 deposit;
        uint256 maxSubmissionCost;
        address excessFeeRefund;
        address callValueRefund;
        uint256 gasLimit;
        uint256 maxFeePerGas;
        bytes data;
        address l2Sender;
    }

    struct TicketArgs {
        address to;
        uint256 l2CallValue;
        uint256 maxSubmissionCost;
        address excessFeeRefund;
        address callValueRefund;
        uint256 gasLimit;
        uint256 maxFeePerGas;
        bytes data;
    }

    struct Deposit {
        address from;
        address to;
        uint256 mint;
        uint256 value;
        uint64 gasLimit;
        bool isCreation;
        bytes data;
        uint32 minGasLimit;
        address crossChainAccount;
        bytes forwarded;
    }

    struct WormholeMessage {
        uint64 sequence;
        uint8 consistencyLevel;
        bytes payload;
        address target;
        uint256 value;
        bytes data;
        address receiver;
        uint16 receiverChainId;
    }

    struct StateSync {
        uint256 id;
        address receiver;
        bytes data;
        address target;
        bytes innerData;
        uint256 value;
    }

    struct PoolSnapshot {
        bytes32 id;
        uint160 sqrtPriceX96;
        uint128 liquidity;
        uint24 protocolFeeBefore;
        uint24 oldPolicyFee;
        uint24 overrideFee;
    }

    struct AssignmentStats {
        uint256[4] perRuleset;
        uint256[4] wasOnCurve;
        uint256[4] hadFamily;
        uint256[8] multipliers;
        uint256[8] multiplierCounts;
        address stableA;
        address stableB;
    }

    struct Delivery {
        string path;
        uint256 gasLimit;
        uint256 gasUsed;
        uint256 innerGasUsed;
    }

    bytes internal expectedSetPolicy;
    Retryable internal arbitrumTicket;
    Retryable internal robinhoodTicket;
    Deposit internal baseDeposit;
    Deposit internal optimismDeposit;
    WormholeMessage internal bnbMessage;
    WormholeMessage internal arcMessage;
    StateSync internal polygonSync;
    string[] internal summary;

    function run() public {
        expectedSetPolicy = abi.encodeCall(IL2V4FeeAdapter.setPolicy, (NEW_POLICY));

        _l1Dispatch();

        _retryableLeg(_arbitrum(), arbitrumTicket);
        _opStackLeg(_base(), baseDeposit, BASE_L1_MESSENGER);
        _opStackLeg(_optimism(), optimismDeposit, OPTIMISM_L1_MESSENGER);
        _wormholeLeg(_bnb(), bnbMessage, BNB_WORMHOLE_RECEIVER, BNB_WORMHOLE_CORE, BNB_WORMHOLE_CHAIN_ID);
        _polygonLeg(_polygon(), polygonSync);
        _retryableLeg(_robinhood(), robinhoodTicket);
        _wormholeLeg(_arc(), arcMessage, ARC_WORMHOLE_RECEIVER, ARC_WORMHOLE_CORE, ARC_WORMHOLE_CHAIN_ID);

        console2.log("");
        console2.log("==== SUMMARY ====");
        for (uint256 i; i < summary.length; i++) {
            console2.log(summary[i]);
        }
    }

    // ---------------------------------------------------------------- L1

    function _l1Dispatch() internal {
        vm.createSelectFork(_rpc("MAINNET_RPC_URL"), vm.envOr("MAINNET_FORK_BLOCK", MAINNET_FORK_BLOCK));
        console2.log("==== Ethereum fork at block", block.number);
        assertEq(IGovernor.ProposalState.unwrap(GOVERNOR.state(PROPOSAL_ID)), 1, "Proposal 104 must be Active");

        (address[] memory targets, uint256[] memory values, string[] memory signatures, bytes[] memory calldatas) =
            GOVERNOR.getActions(PROPOSAL_ID);
        assertEq(targets.length, 8, "Proposal 104 must have 8 actions");
        for (uint256 i; i < 8; i++) {
            assertEq(bytes(signatures[i]).length, 0, "signatures must be empty");
        }
        assertEq(targets[0], ETHEREUM_V4_FEE_ADAPTER, "action 0 target");
        assertEq(calldatas[0], abi.encodeCall(IL2V4FeeAdapter.setPolicy, (ETHEREUM_NEW_POLICY)), "action 0 data");
        assertEq(targets[1], ARBITRUM_INBOX, "action 1 target");
        assertEq(targets[2], BASE_L1_MESSENGER, "action 2 target");
        assertEq(targets[3], OPTIMISM_L1_MESSENGER, "action 3 target");
        assertEq(targets[4], WORMHOLE_SENDER, "action 4 target");
        assertEq(targets[5], FX_ROOT, "action 5 target");
        assertEq(targets[6], ROBINHOOD_INBOX, "action 6 target");
        assertEq(targets[7], WORMHOLE_SENDER, "action 7 target");

        _decodeRetryable(calldatas[1], values[1], arbitrumTicket, 0x6b3C04567CC62fc5D6AB8D50f1bc1Dee161eb2Cc);
        _decodeRetryable(calldatas[6], values[6], robinhoodTicket, 0x6d0009504D129CF5002Dba61D9Ae8575AA79314c);
        _decodeOpMessage(
            calldatas[2], values[2], baseDeposit, BASE_CROSS_CHAIN_ACCOUNT, 0xc53DD825dedBE7814562528A1A30e8e5BCbB4b55
        );
        _decodeOpMessage(
            calldatas[3],
            values[3],
            optimismDeposit,
            OPTIMISM_CROSS_CHAIN_ACCOUNT,
            0xd85393784234fB2ee4f077867A8B78E1aD4cE56B
        );
        _decodeWormhole(
            calldatas[4],
            values[4],
            bnbMessage,
            BNB_WORMHOLE_RECEIVER,
            BNB_WORMHOLE_CHAIN_ID,
            0x66276D2e80784180E4B9b859e4327b9C5646B87c
        );
        _decodeWormhole(
            calldatas[7],
            values[7],
            arcMessage,
            ARC_WORMHOLE_RECEIVER,
            ARC_WORMHOLE_CHAIN_ID,
            0x2f2bd3F43880b9644211f16d861b0672aaB23782
        );
        _decodePolygon(calldatas[5], values[5], 0x59e84309Afa65F084F9c03668583d231afB12cc6);
        _checkArcRouteFromProposal102();

        uint256 submissionFee =
            IL2ArbitrumInbox(ARBITRUM_INBOX).calculateRetryableSubmissionFee(arbitrumTicket.data.length, block.basefee);
        console2.log("L1 basefee", block.basefee, "retryable submission fee", submissionFee);
        assertLe(submissionFee, arbitrumTicket.maxSubmissionCost, "Arbitrum maxSubmissionCost below submission fee");
        assertLe(
            IL2ArbitrumInbox(ROBINHOOD_INBOX)
                .calculateRetryableSubmissionFee(robinhoodTicket.data.length, block.basefee),
            robinhoodTicket.maxSubmissionCost,
            "Robinhood maxSubmissionCost below submission fee"
        );
        assertEq(IL2WormholeL1Core(ETHEREUM_WORMHOLE_CORE).messageFee(), 0, "Wormhole message fee must stay 0");

        _executeL1Actions(targets, values, calldatas);
        console2.log("All 8 L1 actions executed as the Timelock; bridge messages captured from L1 events");
    }

    function _executeL1Actions(address[] memory targets, uint256[] memory values, bytes[] memory calldatas) internal {
        for (uint256 i; i < targets.length; i++) {
            vm.deal(TIMELOCK, TIMELOCK.balance + values[i]);
            vm.recordLogs();
            vm.prank(TIMELOCK);
            (bool ok,) = targets[i].call{ value: values[i] }(calldatas[i]);
            assertTrue(ok, string.concat("L1 action reverted: ", vm.toString(i)));
            _capture(i, vm.getRecordedLogs());
        }
    }

    function _capture(uint256 i, Vm.Log[] memory logs) internal {
        if (i == 1) _captureRetryable(logs, ARBITRUM_INBOX, arbitrumTicket);
        else if (i == 2) _captureDeposit(logs, BASE_PORTAL, BASE_L1_MESSENGER, baseDeposit);
        else if (i == 3) _captureDeposit(logs, OPTIMISM_PORTAL, OPTIMISM_L1_MESSENGER, optimismDeposit);
        else if (i == 4) _captureWormhole(logs, bnbMessage);
        else if (i == 5) _capturePolygon(logs);
        else if (i == 6) _captureRetryable(logs, ROBINHOOD_INBOX, robinhoodTicket);
        else if (i == 7) _captureWormhole(logs, arcMessage);
    }

    /// @dev Arc's receiver and Wormhole chain id were introduced by Proposal 102, which set the Arc V4FeeAdapter.
    function _checkArcRouteFromProposal102() internal view {
        assertEq(IGovernor.ProposalState.unwrap(GOVERNOR.state(102)), 7, "Proposal 102 must be Executed");
        (address[] memory targets,,, bytes[] memory calldatas) = GOVERNOR.getActions(102);
        assertEq(targets[2], WORMHOLE_SENDER, "Proposal 102 Wormhole action");
        (address[] memory arcTargets,, bytes[] memory arcDatas, address receiver, uint16 chainId) =
            abi.decode(_args(calldatas[2]), (address[], uint256[], bytes[], address, uint16));
        assertEq(receiver, ARC_WORMHOLE_RECEIVER, "Proposal 102 Arc receiver");
        assertEq(chainId, ARC_WORMHOLE_CHAIN_ID, "Proposal 102 Arc chain id");
        assertEq(arcTargets[2], 0x8366a39CC670B4001A1121B8F6A443A643e40951, "Proposal 102 Arc PoolManager");
        assertEq(
            arcDatas[2],
            abi.encodeWithSignature("setProtocolFeeController(address)", 0x2f2bd3F43880b9644211f16d861b0672aaB23782),
            "Proposal 102 Arc fee controller"
        );
        console2.log("Proposal 102 routes Arc through receiver", receiver, "on Wormhole chain", chainId);
    }

    function _decodeRetryable(bytes memory data, uint256 value, Retryable storage r, address adapter) internal {
        assertEq(bytes4(data), IArbitrumInbox.createRetryableTicket.selector, "createRetryableTicket selector");
        // The arguments are one static-head tuple; prefixing an offset word lets abi.decode read them as a struct.
        TicketArgs memory t = abi.decode(bytes.concat(bytes32(uint256(32)), _args(data)), (TicketArgs));
        r.to = t.to;
        r.l2CallValue = t.l2CallValue;
        r.maxSubmissionCost = t.maxSubmissionCost;
        r.excessFeeRefund = t.excessFeeRefund;
        r.callValueRefund = t.callValueRefund;
        r.gasLimit = t.gasLimit;
        r.maxFeePerGas = t.maxFeePerGas;
        r.data = t.data;
        r.deposit = value;
        assertEq(r.to, adapter, "retryable target");
        assertEq(r.l2CallValue, 0, "retryable call value");
        assertEq(r.excessFeeRefund, ALIASED_TIMELOCK, "excess fee refund");
        assertEq(r.callValueRefund, ALIASED_TIMELOCK, "call value refund");
        assertEq(value, r.maxSubmissionCost + r.gasLimit * r.maxFeePerGas, "retryable deposit");
        assertEq(r.data, expectedSetPolicy, "retryable inner call");
    }

    function _decodeOpMessage(
        bytes memory data,
        uint256 value,
        Deposit storage d,
        address crossChainAccount,
        address adapter
    )
        internal
    {
        assertEq(bytes4(data), ICrossDomainMessenger.sendMessage.selector, "sendMessage selector");
        assertEq(value, 0, "sendMessage value");
        bytes memory message;
        (d.crossChainAccount, message, d.minGasLimit) = abi.decode(_args(data), (address, bytes, uint32));
        assertEq(d.crossChainAccount, crossChainAccount, "CrossChainAccount target");
        assertEq(bytes4(message), ICrossChainAccount.forward.selector, "forward selector");
        (address target, bytes memory inner) = abi.decode(_args(message), (address, bytes));
        assertEq(target, adapter, "forward target");
        assertEq(inner, expectedSetPolicy, "forwarded inner call");
        d.forwarded = message;
    }

    function _decodeWormhole(
        bytes memory data,
        uint256 value,
        WormholeMessage storage w,
        address receiver,
        uint16 chainId,
        address adapter
    )
        internal
    {
        assertEq(bytes4(data), IUniswapWormholeMessageSender.sendMessage.selector, "Wormhole sendMessage selector");
        assertEq(value, 0, "Wormhole value");
        (address[] memory t, uint256[] memory v, bytes[] memory d, address r, uint16 cid) =
            abi.decode(_args(data), (address[], uint256[], bytes[], address, uint16));
        assertEq(t.length, 1, "Wormhole target count");
        assertEq(v.length, 1, "Wormhole value count");
        assertEq(d.length, 1, "Wormhole data count");
        w.target = t[0];
        w.value = v[0];
        w.data = d[0];
        w.receiver = r;
        w.receiverChainId = cid;
        assertEq(w.receiver, receiver, "Wormhole receiver");
        assertEq(w.receiverChainId, chainId, "Wormhole chain id");
        assertEq(w.target, adapter, "Wormhole target");
        assertEq(w.value, 0, "Wormhole value");
        assertEq(w.data, expectedSetPolicy, "Wormhole inner call");
    }

    function _decodePolygon(bytes memory data, uint256 value, address adapter) internal {
        assertEq(bytes4(data), IFxRoot.sendMessageToChild.selector, "sendMessageToChild selector");
        assertEq(value, 0, "FxRoot value");
        (address receiver, bytes memory message) = abi.decode(_args(data), (address, bytes));
        assertEq(receiver, POLYGON_ETHEREUM_PROXY, "FxRoot receiver");
        (address[] memory t, bytes[] memory d, uint256[] memory v) =
            abi.decode(message, (address[], bytes[], uint256[]));
        assertEq(t.length, 1, "Polygon target count");
        assertEq(d.length, 1, "Polygon data count");
        assertEq(v.length, 1, "Polygon value count");
        polygonSync.target = t[0];
        polygonSync.innerData = d[0];
        polygonSync.value = v[0];
        assertEq(polygonSync.target, adapter, "Polygon target");
        assertEq(polygonSync.value, 0, "Polygon value");
        assertEq(polygonSync.innerData, expectedSetPolicy, "Polygon inner call");
    }

    function _captureRetryable(Vm.Log[] memory logs, address inbox, Retryable storage r) internal {
        address bridge = IL2ArbitrumInbox(inbox).bridge();
        bytes32 delivered = keccak256("MessageDelivered(uint256,bytes32,address,uint8,address,bytes32,uint256,uint64)");
        bytes32 inboxDelivered = keccak256("InboxMessageDelivered(uint256,bytes)");
        uint256 found;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == bridge && logs[i].topics[0] == delivered) {
                (address from, uint8 kind, address sender,,,) =
                    abi.decode(logs[i].data, (address, uint8, address, bytes32, uint256, uint64));
                assertEq(from, inbox, "bridge message inbox");
                assertEq(kind, 9, "retryable message kind");
                r.l2Sender = sender;
                found++;
            }
            if (logs[i].emitter == inbox && logs[i].topics[0] == inboxDelivered) {
                bytes memory m = abi.decode(logs[i].data, (bytes));
                assertEq(address(uint160(_word(m, 0))), r.to, "ticket to");
                assertEq(_word(m, 1), r.l2CallValue, "ticket call value");
                assertEq(_word(m, 2), r.deposit, "ticket deposit");
                assertEq(_word(m, 3), r.maxSubmissionCost, "ticket submission cost");
                assertEq(address(uint160(_word(m, 4))), r.excessFeeRefund, "ticket excess fee refund");
                assertEq(address(uint160(_word(m, 5))), r.callValueRefund, "ticket call value refund");
                assertEq(_word(m, 6), r.gasLimit, "ticket gas limit");
                assertEq(_word(m, 7), r.maxFeePerGas, "ticket max fee per gas");
                assertEq(_slice(m, 9 * 32, _word(m, 8)), r.data, "ticket data");
                found++;
            }
        }
        assertEq(found, 2, "retryable events");
        assertEq(r.l2Sender, ALIASED_TIMELOCK, "retryable L2 sender must be the aliased Timelock");
    }

    function _captureDeposit(Vm.Log[] memory logs, address portal, address l1Messenger, Deposit storage d) internal {
        bytes32 topic = keccak256("TransactionDeposited(address,address,uint256,bytes)");
        uint256 found;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != portal || logs[i].topics[0] != topic) continue;
            d.from = address(uint160(uint256(logs[i].topics[1])));
            d.to = address(uint160(uint256(logs[i].topics[2])));
            bytes memory opaque = abi.decode(logs[i].data, (bytes));
            d.mint = _word(opaque, 0);
            d.value = _word(opaque, 1);
            d.gasLimit = uint64(bytes8(_slice(opaque, 64, 8)));
            d.isCreation = opaque[72] != bytes1(0);
            d.data = _slice(opaque, 73, opaque.length - 73);
            found++;
        }
        assertEq(found, 1, "TransactionDeposited event");
        assertEq(d.from, _alias(l1Messenger), "deposit from must be the aliased L1 messenger");
        assertEq(d.to, L2_MESSENGER, "deposit to");
        assertEq(d.mint + d.value, 0, "deposit value");
        assertFalse(d.isCreation, "deposit creation");
        (uint256 nonce, address sender, address target, uint256 value, uint256 minGas, bytes memory message) =
            abi.decode(_args(d.data), (uint256, address, address, uint256, uint256, bytes));
        assertEq(nonce >> 240, 1, "message version");
        assertEq(sender, TIMELOCK, "xDomain sender");
        assertEq(target, d.crossChainAccount, "relay target");
        assertEq(value, 0, "relay value");
        assertEq(minGas, d.minGasLimit, "relay min gas");
        assertEq(message, d.forwarded, "relay message");
    }

    function _captureWormhole(Vm.Log[] memory logs, WormholeMessage storage w) internal {
        bytes32 topic = keccak256("LogMessagePublished(address,uint64,uint32,bytes,uint8)");
        uint256 found;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != ETHEREUM_WORMHOLE_CORE || logs[i].topics[0] != topic) continue;
            assertEq(address(uint160(uint256(logs[i].topics[1]))), WORMHOLE_SENDER, "Wormhole emitter");
            uint32 nonce;
            (w.sequence, nonce, w.payload, w.consistencyLevel) =
                abi.decode(logs[i].data, (uint64, uint32, bytes, uint8));
            found++;
        }
        assertEq(found, 1, "LogMessagePublished event");
        bytes memory payload = w.payload;
        (, address[] memory t, uint256[] memory v, bytes[] memory d, address receiver, uint16 chainId) =
            abi.decode(payload, (bytes32, address[], uint256[], bytes[], address, uint16));
        assertEq(t.length, 1, "payload target count");
        assertEq(t[0], w.target, "payload target");
        assertEq(v[0], w.value, "payload value");
        assertEq(d[0], w.data, "payload data");
        assertEq(receiver, w.receiver, "payload receiver");
        assertEq(chainId, w.receiverChainId, "payload chain");
    }

    function _capturePolygon(Vm.Log[] memory logs) internal {
        bytes32 topic = keccak256("StateSynced(uint256,address,bytes)");
        uint256 found;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != STATE_SENDER || logs[i].topics[0] != topic) continue;
            polygonSync.id = uint256(logs[i].topics[1]);
            polygonSync.receiver = address(uint160(uint256(logs[i].topics[2])));
            polygonSync.data = abi.decode(logs[i].data, (bytes));
            found++;
        }
        assertEq(found, 1, "StateSynced event");
        assertEq(polygonSync.receiver, POLYGON_FX_CHILD, "state sync receiver");
        (address rootSender, address receiver, bytes memory message) =
            abi.decode(polygonSync.data, (address, address, bytes));
        assertEq(rootSender, TIMELOCK, "FxRoot message sender");
        assertEq(receiver, POLYGON_ETHEREUM_PROXY, "FxChild receiver");
        (address[] memory t, bytes[] memory d,) = abi.decode(message, (address[], bytes[], uint256[]));
        assertEq(t[0], polygonSync.target, "state sync target");
        assertEq(d[0], polygonSync.innerData, "state sync data");
    }

    // ---------------------------------------------------------------- legs

    function _retryableLeg(DestChain memory c, Retryable memory r) internal {
        _selectChain(c);
        PoolSnapshot[] memory snaps = _preState(c);
        console2.log("ticket gasLimit", r.gasLimit, "maxFeePerGas", r.maxFeePerGas);
        console2.log("L2 basefee at fork block", block.basefee);
        assertGe(r.maxFeePerGas, block.basefee, "maxFeePerGas below L2 basefee: auto-redeem would not run");
        console2.log("auto-redeem viable: maxFeePerGas / basefee (x100) =", r.maxFeePerGas * 100 / block.basefee);

        uint256 available = r.gasLimit - _intrinsicGas(r.data);
        _freshFork(c);
        vm.startStateDiffRecording();
        vm.prank(r.l2Sender);
        (bool ok, bytes memory ret) = r.to.call{ gas: available, value: r.l2CallValue }(r.data);
        Vm.Gas memory g = vm.lastCallGas();
        Vm.AccountAccess[] memory diff = vm.stopAndReturnStateDiff();
        assertTrue(ok, string.concat("retryable execution reverted: ", vm.toString(ret)));
        Delivery memory dl = Delivery("retryable executed as the aliased Timelock", r.gasLimit, g.gasTotalUsed, 0);
        _postState(c, snaps, diff, address(0), dl);
    }

    function _opStackLeg(DestChain memory c, Deposit memory d, address l1Messenger) internal {
        _selectChain(c);
        PoolSnapshot[] memory snaps = _preState(c);
        assertEq(IL2CrossDomainMessenger(L2_MESSENGER).otherMessenger(), l1Messenger, "L2 messenger counterpart");
        assertEq(address(uint160(uint256(vm.load(d.crossChainAccount, bytes32(0))))), L2_MESSENGER, "CCA messenger");
        assertEq(address(uint160(uint256(vm.load(d.crossChainAccount, bytes32(uint256(1)))))), TIMELOCK, "CCA l1Owner");
        assertEq(c.receiver, d.crossChainAccount, "CCA is the adapter owner");

        uint256 inner = _measureForward(c, d);
        bytes32 versionedHash = keccak256(d.data);
        assertFalse(IL2CrossDomainMessenger(L2_MESSENGER).successfulMessages(versionedHash), "message already relayed");
        uint256 available = uint256(d.gasLimit) - _intrinsicGas(d.data);
        console2.log("deposit gasLimit", d.gasLimit, "minGasLimit", d.minGasLimit);

        _freshFork(c);
        vm.startStateDiffRecording();
        vm.prank(d.from);
        (bool ok,) = d.to.call{ gas: available, value: d.value }(d.data);
        Vm.Gas memory g = vm.lastCallGas();
        Vm.AccountAccess[] memory diff = vm.stopAndReturnStateDiff();
        assertTrue(ok, "relayMessage reverted");
        assertTrue(IL2CrossDomainMessenger(L2_MESSENGER).successfulMessages(versionedHash), "message not relayed");
        assertFalse(IL2CrossDomainMessenger(L2_MESSENGER).failedMessages(versionedHash), "message marked failed");
        Delivery memory dl = Delivery(
            "L2CrossDomainMessenger.relayMessage as the aliased L1 messenger", d.gasLimit, g.gasTotalUsed, inner
        );
        _postState(c, snaps, diff, L2_MESSENGER, dl);
    }

    function _measureForward(DestChain memory c, Deposit memory d) internal returns (uint256 used) {
        _freshFork(c);
        uint256 snap = vm.snapshotState();
        vm.mockCall(
            L2_MESSENGER,
            abi.encodeWithSelector(IL2CrossDomainMessenger.xDomainMessageSender.selector),
            abi.encode(TIMELOCK)
        );
        vm.prank(L2_MESSENGER);
        (bool ok,) = d.crossChainAccount.call{ gas: d.minGasLimit }(d.forwarded);
        used = vm.lastCallGas().gasTotalUsed;
        assertTrue(ok, "forward fails within minGasLimit");
        assertEq(IL2V4FeeAdapter(c.adapter).policy(), NEW_POLICY, "forward did not set the policy");
        vm.clearMockedCalls();
        vm.revertToState(snap);
    }

    function _wormholeLeg(
        DestChain memory c,
        WormholeMessage memory w,
        address receiver,
        address core,
        uint16 wormholeChainId
    )
        internal
    {
        _selectChain(c);
        PoolSnapshot[] memory snaps = _preState(c);
        assertEq(c.receiver, receiver, "Wormhole receiver owns the adapter");
        assertEq(
            IL2WormholeReceiver(receiver).messageSender(), bytes32(uint256(uint160(WORMHOLE_SENDER))), "trusted sender"
        );
        assertEq(IL2WormholeCore(core).chainId(), wormholeChainId, "Wormhole core chain id");
        if (wormholeChainId == ARC_WORMHOLE_CHAIN_ID) {
            assertEq(IL2ArcWormholeReceiver(receiver).chainId(), wormholeChainId, "receiver chain id");
        }
        uint64 nextMinimum = uint64(uint256(vm.load(receiver, bytes32(0))));
        console2.log("receiver nextMinimumSequence", nextMinimum, "L1 sequence", w.sequence);
        assertGe(w.sequence, nextMinimum, "sequence already consumed on the receiver");

        L2WormholeVM memory m;
        m.version = 1;
        m.timestamp = uint32(block.timestamp);
        m.emitterChainId = 2;
        m.emitterAddress = bytes32(uint256(uint160(WORMHOLE_SENDER)));
        m.sequence = w.sequence;
        m.consistencyLevel = w.consistencyLevel;
        m.payload = w.payload;
        m.guardianSetIndex = IL2WormholeCore(core).getCurrentGuardianSetIndex();
        m.hash = keccak256(w.payload);
        _freshFork(c);
        vm.mockCall(core, abi.encodeWithSelector(IL2WormholeCore.parseAndVerifyVM.selector), abi.encode(m, true, ""));

        vm.startStateDiffRecording();
        vm.prank(RELAYER);
        IL2WormholeReceiver(receiver).receiveMessage(hex"01");
        Vm.Gas memory g = vm.lastCallGas();
        Vm.AccountAccess[] memory diff = vm.stopAndReturnStateDiff();
        vm.clearMockedCalls();
        assertEq(uint64(uint256(vm.load(receiver, bytes32(0)))), w.sequence + 1, "receiver sequence not consumed");
        Delivery memory dl = Delivery(
            "UniswapWormholeMessageReceiver.receiveMessage with the L1 payload (VAA signatures mocked)",
            0,
            g.gasTotalUsed,
            0
        );
        _postState(c, snaps, diff, receiver, dl);
    }

    function _polygonLeg(DestChain memory c, StateSync memory s) internal {
        _selectChain(c);
        PoolSnapshot[] memory snaps = _preState(c);
        assertEq(IL2EthereumProxy(POLYGON_ETHEREUM_PROXY).fxChild(), POLYGON_FX_CHILD, "EthereumProxy fxChild");
        assertEq(IL2EthereumProxy(POLYGON_ETHEREUM_PROXY).l1Owner(), TIMELOCK, "EthereumProxy l1Owner");
        assertEq(IL2FxChild(POLYGON_FX_CHILD).fxRoot(), FX_ROOT, "FxChild fxRoot");

        _freshFork(c);
        vm.startStateDiffRecording();
        vm.prank(POLYGON_STATE_RECEIVER);
        IL2FxChild(POLYGON_FX_CHILD).onStateReceive{ gas: POLYGON_STATE_SYNC_GAS }(s.id, s.data);
        Vm.Gas memory g = vm.lastCallGas();
        Vm.AccountAccess[] memory diff = vm.stopAndReturnStateDiff();
        Delivery memory dl = Delivery(
            "FxChild.onStateReceive as the StateReceiver system contract", POLYGON_STATE_SYNC_GAS, g.gasTotalUsed, 0
        );
        _postState(c, snaps, diff, address(0), dl);
    }

    // ---------------------------------------------------------------- shared checks

    /// @dev A new fork instance at the same block starts with cold storage, so measured gas matches a fresh L2
    /// transaction.
    function _freshFork(DestChain memory c) internal {
        vm.createSelectFork(_rpc(c.rpcEnv), c.forkBlock);
    }

    function _selectChain(DestChain memory c) internal {
        vm.createSelectFork(_rpc(c.rpcEnv), c.forkBlock);
        console2.log("");
        console2.log(string.concat("==== ", c.name, " fork at block"), c.forkBlock);
        assertEq(block.chainid, c.chainId, "unexpected chain id");
    }

    function _preState(DestChain memory c) internal view returns (PoolSnapshot[] memory snaps) {
        IL2V4FeeAdapter adapter = IL2V4FeeAdapter(c.adapter);
        assertGt(c.adapter.code.length, 0, "adapter has no code");
        assertEq(adapter.owner(), c.receiver, "adapter owner is not the governance receiver");
        assertEq(adapter.feeSetter(), c.receiver, "adapter fee setter");
        assertEq(adapter.policy(), c.oldPolicy, "current policy");
        assertEq(address(uint160(uint256(vm.load(c.adapter, POLICY_SLOT)))), c.oldPolicy, "policy storage slot");
        assertEq(adapter.POOL_MANAGER(), c.poolManager, "adapter pool manager");
        assertEq(adapter.TOKEN_JAR(), c.tokenJar, "adapter token jar");
        assertEq(IL2PoolManager(c.poolManager).protocolFeeController(), c.adapter, "fee controller");
        assertGt(NEW_POLICY.code.length, 0, "new policy has no code");
        console2.log("adapter", c.adapter);
        console2.log("owner and fee setter (governance receiver)", c.receiver);
        console2.log("policy before", c.oldPolicy);

        (L2PoolKey[] memory keys,) = _pools(c.chainId);
        snaps = new PoolSnapshot[](keys.length);
        for (uint256 i; i < keys.length; i++) {
            PoolSnapshot memory s = snaps[i];
            s.id = keccak256(abi.encode(keys[i]));
            (s.sqrtPriceX96, s.protocolFeeBefore) = _slot0(c.poolManager, s.id);
            s.liquidity = _liquidity(c.poolManager, s.id);
            s.oldPolicyFee = adapter.getFee(keys[i]);
            s.overrideFee = adapter.poolOverrides(s.id);
            assertGt(s.sqrtPriceX96, 0, "pool not initialized");
        }
    }

    function _postState(
        DestChain memory c,
        PoolSnapshot[] memory snaps,
        Vm.AccountAccess[] memory diff,
        address bridgeBookkeeping,
        Delivery memory dl
    )
        internal
    {
        IL2V4FeeAdapter adapter = IL2V4FeeAdapter(c.adapter);
        assertEq(adapter.policy(), NEW_POLICY, "policy not updated");
        assertEq(adapter.owner(), c.receiver, "owner changed");
        assertEq(adapter.feeSetter(), c.receiver, "fee setter changed");
        assertEq(adapter.POOL_MANAGER(), c.poolManager, "pool manager changed");
        assertEq(adapter.TOKEN_JAR(), c.tokenJar, "token jar changed");
        assertEq(IL2PoolManager(c.poolManager).protocolFeeController(), c.adapter, "fee controller changed");
        uint256 changed = _assertOnlyPolicySlotChanged(diff, c.adapter, bridgeBookkeeping);
        console2.log("delivery path:", dl.path);
        console2.log("gas used by delivered call", dl.gasUsed, "gas limit carried by the message", dl.gasLimit);
        if (dl.innerGasUsed != 0) console2.log("gas used by CrossChainAccount.forward", dl.innerGasUsed);
        console2.log("policy after", adapter.policy(), "storage slots changed", changed);

        _checkPolicyConfig(c);
        _checkAssignments(c);
        _checkUnassignedAggregators(c);
        _pushFees(c, snaps);

        summary.push(
            string.concat(
                c.name,
                ": PASS, policy ",
                vm.toString(c.oldPolicy),
                " -> ",
                vm.toString(NEW_POLICY),
                ", gas used ",
                vm.toString(dl.gasUsed),
                dl.gasLimit == 0 ? " (no gas limit in message)" : string.concat(" of ", vm.toString(dl.gasLimit))
            )
        );
    }

    function _assertOnlyPolicySlotChanged(
        Vm.AccountAccess[] memory diff,
        address adapter,
        address bookkeeping
    )
        internal
        view
        returns (uint256 changed)
    {
        bool policyChanged;
        for (uint256 i; i < diff.length; i++) {
            assertEq(diff[i].value, 0, "delivery moved ETH");
            for (uint256 j; j < diff[i].storageAccesses.length; j++) {
                Vm.StorageAccess memory s = diff[i].storageAccesses[j];
                if (!s.isWrite || s.reverted || !_firstWrite(diff, i, j)) continue;
                if (vm.load(s.account, s.slot) == s.previousValue) continue;
                changed++;
                if (s.account == adapter && s.slot == POLICY_SLOT) {
                    policyChanged = true;
                    continue;
                }
                assertTrue(
                    bookkeeping != address(0) && s.account == bookkeeping,
                    string.concat(
                        "unexpected storage change at ", vm.toString(s.account), " slot ", vm.toString(s.slot)
                    )
                );
            }
        }
        assertTrue(policyChanged, "adapter policy slot did not change");
    }

    function _firstWrite(Vm.AccountAccess[] memory diff, uint256 i0, uint256 j0) internal pure returns (bool) {
        Vm.StorageAccess memory target = diff[i0].storageAccesses[j0];
        for (uint256 i; i <= i0; i++) {
            uint256 end = i == i0 ? j0 : diff[i].storageAccesses.length;
            for (uint256 j; j < end; j++) {
                Vm.StorageAccess memory s = diff[i].storageAccesses[j];
                if (s.isWrite && !s.reverted && s.account == target.account && s.slot == target.slot) return false;
            }
        }
        return true;
    }

    function _checkPolicyConfig(DestChain memory c) internal view {
        IL2V4FeePolicy policy = IL2V4FeePolicy(NEW_POLICY);
        assertEq(policy.owner(), c.receiver, "policy owner");
        assertEq(policy.feeSetter(), c.receiver, "policy fee setter");
        assertEq(policy.defaultFee(), 0, "global default must be 0");
        assertEq(policy.rulesets(address(0)), HOOKLESS_RULESET, "hookless ruleset");
        assertEq(policy.rulesets(NATIVE_MATH_KEY), address(0), "hooked static fee pools must have no ruleset");
        assertEq(policy.rulesets(AGGREGATOR_KEY), AGGREGATOR_RULESET, "aggregator ruleset key");
        L2PoolKey memory unassigned = L2PoolKey(address(0), address(0xBEEF), 3000, 60, UNASSIGNED_HOOK);
        assertEq(policy.computeFee(unassigned), 0, "unassigned hooked static fee pool must pay 0");

        uint256 n = IL2StaticCurveRuleset(HOOKLESS_RULESET).feeBucketsLength();
        assertEq(n, IL2LegacyV4FeePolicy(c.oldPolicy).feeBucketsLength(), "bucket count differs from current curve");
        for (uint256 i; i < n; i++) {
            (uint24 floorNew, uint24 alphaNew, uint32 betaNew) = IL2StaticCurveRuleset(HOOKLESS_RULESET).feeBucket(i);
            (uint24 floorOld, uint24 alphaOld, uint32 betaOld) = IL2LegacyV4FeePolicy(c.oldPolicy).feeBucket(i);
            assertEq(floorNew, floorOld, "bucket floor");
            assertEq(alphaNew, alphaOld, "bucket alpha");
            assertEq(betaNew, betaOld, "bucket beta");
        }
        console2.log("hookless ruleset buckets equal to the current policy curve:", n);
        assertFalse(IL2LegacyV4FeePolicy(c.oldPolicy).isHookedNativeMathFeeOn(), "current policy charges hooked pools");

        IL2AggregatorRuleset agg = IL2AggregatorRuleset(AGGREGATOR_RULESET);
        assertEq(agg.owner(), c.receiver, "aggregator ruleset owner");
        assertEq(agg.VOLATILE_PAIR_FEE(), c.aggVolatileFee, "aggregator volatile fee");
        assertEq(agg.STABLE_PAIR_FEE(), c.aggStableFee, "aggregator stable fee");
        (address[] memory currencies, bytes32[] memory ids) = _currencyIds(c.chainId);
        for (uint256 i; i < currencies.length; i++) {
            assertEq(agg.id(currencies[i]), ids[i], "aggregator currency id");
        }
        console2.log("aggregator fees (pips) volatile/stable", c.aggVolatileFee, c.aggStableFee);
        console2.log("aggregator stable-pair currencies checked", currencies.length);
    }

    function _checkAssignments(DestChain memory c) internal view {
        (address[] memory hooks, address[] memory rulesets) = _assignments(c.chainId);
        AssignmentStats memory st;
        {
            (address[] memory currencies, bytes32[] memory ids) = _currencyIds(c.chainId);
            (st.stableA, st.stableB) = _stablePair(currencies, ids);
        }
        for (uint256 i; i < hooks.length; i++) {
            _checkAssignment(c, hooks[i], rulesets[i], st);
        }
        console2.log("hook assignments verified:", hooks.length);
        console2.log("  aggregator", st.perRuleset[1], "static curve", st.perRuleset[0]);
        console2.log("  StablePair", st.perRuleset[2], "VolatilePair", st.perRuleset[3]);
        console2.log("  static-curve hooks already on the hookless curve in the current policy", st.wasOnCurve[0]);
        console2.log("  aggregator hooks with an explicit family in the current policy", st.hadFamily[1]);
        for (uint256 m; m < 8 && st.multipliers[m] != 0; m++) {
            console2.log(
                "  aggregator hooks with protocolFeeMultiplier", st.multipliers[m], "count", st.multiplierCounts[m]
            );
        }
    }

    function _checkAssignment(
        DestChain memory c,
        address hook,
        address ruleset,
        AssignmentStats memory st
    )
        internal
        view
    {
        assertEq(IL2V4FeePolicy(NEW_POLICY).rulesets(hook), ruleset, "hook ruleset");
        assertGt(hook.code.length, 0, "assigned hook has no code");
        uint256 k = _rulesetIndex(ruleset);
        st.perRuleset[k]++;
        uint8 family = IL2LegacyV4FeePolicy(c.oldPolicy).hookFamilyId(hook);
        if (family == 255) st.wasOnCurve[k]++;
        if (family != 0) st.hadFamily[k]++;
        if (ruleset == AGGREGATOR_RULESET) {
            uint24 multiplier = _checkAggregatorHook(c, hook, st.stableA, st.stableB);
            for (uint256 m; m < 8; m++) {
                if (st.multipliers[m] == multiplier || st.multipliers[m] == 0) {
                    st.multipliers[m] = multiplier;
                    st.multiplierCounts[m]++;
                    break;
                }
            }
        }
        if (ruleset == HOOKLESS_RULESET) {
            L2PoolKey memory key = L2PoolKey(address(0), address(0xBEEF), 3000, 60, hook);
            assertEq(
                IL2V4FeePolicy(NEW_POLICY).computeFee(key),
                IL2StaticCurveRuleset(HOOKLESS_RULESET).getFeeForLpFee(3000),
                "static curve hook fee"
            );
        }
    }

    function _checkAggregatorHook(
        DestChain memory c,
        address hook,
        address stableA,
        address stableB
    )
        internal
        view
        returns (uint24 multiplier)
    {
        multiplier = IL2AggregatorHook(hook).protocolFeeMultiplier();
        assertGt(multiplier, 0, "aggregator multiplier is zero");
        assertLe(multiplier, c.aggStableFee, "aggregator multiplier above the stable fee: ruleset reverts");
        L2PoolKey memory stableKey = L2PoolKey(stableA, stableB, 0, 1, hook);
        L2PoolKey memory volatileKey = L2PoolKey(stableA, address(0xBEEF), 0, 1, hook);
        assertEq(
            IL2V4FeePolicy(NEW_POLICY).computeFee(stableKey), _aggregatorFee(c.aggStableFee, multiplier), "stable fee"
        );
        assertEq(
            IL2V4FeePolicy(NEW_POLICY).computeFee(volatileKey),
            _aggregatorFee(c.aggVolatileFee, multiplier),
            "volatile fee"
        );
    }

    function _pushFees(DestChain memory c, PoolSnapshot[] memory snaps) internal {
        (L2PoolKey[] memory keys, uint8[] memory kinds) = _pools(c.chainId);
        IL2V4FeeAdapter adapter = IL2V4FeeAdapter(c.adapter);
        uint24[] memory expected = new uint24[](keys.length);
        for (uint256 i; i < keys.length; i++) {
            uint24 policyFee = IL2V4FeePolicy(NEW_POLICY).computeFee(keys[i]);
            expected[i] = snaps[i].overrideFee == 0 ? policyFee : adapter.getFee(keys[i]);
            assertEq(adapter.getFee(keys[i]), expected[i], "adapter fee differs from policy fee");
            if (kinds[i] == 0) assertEq(policyFee, snaps[i].oldPolicyFee, "hookless pool fee changed");
            if (kinds[i] == 1) {
                bool stable = _isStable(keys[i]);
                uint24 multiplier = IL2AggregatorHook(keys[i].hooks).protocolFeeMultiplier();
                assertEq(
                    policyFee,
                    _aggregatorFee(stable ? c.aggStableFee : c.aggVolatileFee, multiplier),
                    "aggregator pool fee"
                );
            }
            if (kinds[i] == 2 || kinds[i] == 3) {
                address ruleset = kinds[i] == 2 ? STABLE_PAIR_RULESET : VOLATILE_PAIR_RULESET;
                assertEq(IL2V4FeePolicy(NEW_POLICY).rulesets(keys[i].hooks), ruleset, "pair hook ruleset");
                uint24 lpFee = IL2PairHookRuleset(ruleset).lpFee(keys[i]);
                assertEq(policyFee, IL2StaticCurveRuleset(HOOKLESS_RULESET).getFeeForLpFee(lpFee), "pair hook fee");
            }
        }

        vm.prank(FEE_PUSHER);
        adapter.batchTriggerFeeUpdate(keys);

        console2.log("pools pushed through batchTriggerFeeUpdate:", keys.length);
        console2.log("  fees in pips per direction (zeroForOne/oneForZero); 1000 pips = 10 bp");
        for (uint256 i; i < keys.length; i++) {
            (, uint24 protocolFeeAfter) = _slot0(c.poolManager, snaps[i].id);
            assertEq(protocolFeeAfter, expected[i], "pushed protocol fee differs from the policy");
            console2.log(
                string.concat(
                    "  ",
                    _kindName(kinds[i]),
                    " ",
                    vm.toString(keys[i].currency0),
                    "/",
                    vm.toString(keys[i].currency1),
                    " fee ",
                    vm.toString(keys[i].fee),
                    " ts ",
                    vm.toString(int256(keys[i].tickSpacing))
                )
            );
            console2.log(
                string.concat(
                    "      hook ",
                    vm.toString(keys[i].hooks),
                    " liquidity ",
                    vm.toString(snaps[i].liquidity),
                    " current policy fee ",
                    _feeString(snaps[i].oldPolicyFee),
                    " | pushed protocolFee ",
                    _feeString(snaps[i].protocolFeeBefore),
                    " -> ",
                    _feeString(protocolFeeAfter),
                    snaps[i].overrideFee == 0 ? "" : " (pool override)"
                )
            );
        }
    }

    // ---------------------------------------------------------------- helpers

    function _rpc(string memory envName) internal view returns (string memory url) {
        url = vm.envString(envName);
        if (!vm.contains(url, "://")) url = string.concat("http://", url);
    }

    function _aggregatorFee(uint24 fee, uint24 multiplier) internal pure returns (uint24) {
        uint24 perDirection = fee / multiplier;
        if (perDirection > 1000) perDirection = 1000;
        return (perDirection << 12) | perDirection;
    }

    function _isStable(L2PoolKey memory key) internal view returns (bool) {
        bytes32 a = IL2AggregatorRuleset(AGGREGATOR_RULESET).id(key.currency0);
        return a != bytes32(0) && a == IL2AggregatorRuleset(AGGREGATOR_RULESET).id(key.currency1);
    }

    function _stablePair(address[] memory currencies, bytes32[] memory ids) internal pure returns (address, address) {
        for (uint256 i; i < currencies.length; i++) {
            for (uint256 j = i + 1; j < currencies.length; j++) {
                if (ids[i] == ids[j]) {
                    return
                        currencies[i] < currencies[j] ? (currencies[i], currencies[j]) : (currencies[j], currencies[i]);
                }
            }
        }
        revert("no stable pair in currency list");
    }

    function _rulesetIndex(address ruleset) internal pure returns (uint256) {
        if (ruleset == HOOKLESS_RULESET) return 0;
        if (ruleset == AGGREGATOR_RULESET) return 1;
        if (ruleset == STABLE_PAIR_RULESET) return 2;
        if (ruleset == VOLATILE_PAIR_RULESET) return 3;
        revert("unknown ruleset");
    }

    function _kindName(uint8 kind) internal pure returns (string memory) {
        if (kind == 0) return "hookless   ";
        if (kind == 1) return "aggregator ";
        if (kind == 2) return "stablePair ";
        return "volatilePair";
    }

    function _feeString(uint24 fee) internal pure returns (string memory) {
        return string.concat(vm.toString(uint256(fee & 0xFFF)), "/", vm.toString(uint256(fee >> 12)));
    }

    function _slot0(
        address poolManager,
        bytes32 poolId
    )
        internal
        view
        returns (uint160 sqrtPriceX96, uint24 protocolFee)
    {
        uint256 data =
            uint256(IL2PoolManager(poolManager).extsload(keccak256(abi.encodePacked(poolId, bytes32(uint256(6))))));
        sqrtPriceX96 = uint160(data);
        protocolFee = uint24(data >> 184);
    }

    function _liquidity(address poolManager, bytes32 poolId) internal view returns (uint128) {
        bytes32 stateSlot = keccak256(abi.encodePacked(poolId, bytes32(uint256(6))));
        return uint128(uint256(IL2PoolManager(poolManager).extsload(bytes32(uint256(stateSlot) + 3))));
    }

    function _intrinsicGas(bytes memory data) internal pure returns (uint256 gas) {
        gas = 21_000;
        for (uint256 i; i < data.length; i++) {
            gas += data[i] == 0 ? 4 : 16;
        }
    }

    function _alias(address l1) internal pure returns (address) {
        unchecked {
            return address(uint160(l1) + ALIAS_OFFSET);
        }
    }

    function _args(bytes memory callData) internal pure returns (bytes memory) {
        return _slice(callData, 4, callData.length - 4);
    }

    function _slice(bytes memory b, uint256 start, uint256 len) internal pure returns (bytes memory out) {
        out = new bytes(len);
        for (uint256 i; i < len; i++) {
            out[i] = b[start + i];
        }
    }

    function _word(bytes memory b, uint256 index) internal pure returns (uint256 w) {
        assembly {
            w := mload(add(add(b, 32), mul(index, 32)))
        }
    }

    // ---------------------------------------------------------------- chains

    function _arbitrum() internal view returns (DestChain memory) {
        return DestChain({
            name: "Arbitrum One",
            rpcEnv: "ARBITRUM_RPC_URL",
            forkBlock: vm.envOr("ARBITRUM_FORK_BLOCK", ARBITRUM_FORK_BLOCK),
            chainId: 42_161,
            adapter: 0x6b3C04567CC62fc5D6AB8D50f1bc1Dee161eb2Cc,
            receiver: ALIASED_TIMELOCK,
            oldPolicy: 0x8F6a5A19Ff1adc6AA9456d6b201fA4FC7589BD0B,
            poolManager: 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32,
            tokenJar: 0x95E337C5B155385945D407f5396387D0c2a3A263,
            aggVolatileFee: 1000,
            aggStableFee: 300
        });
    }

    function _base() internal view returns (DestChain memory) {
        return DestChain({
            name: "Base",
            rpcEnv: "BASE_RPC_URL",
            forkBlock: vm.envOr("BASE_FORK_BLOCK", BASE_FORK_BLOCK),
            chainId: 8453,
            adapter: 0xc53DD825dedBE7814562528A1A30e8e5BCbB4b55,
            receiver: BASE_CROSS_CHAIN_ACCOUNT,
            oldPolicy: 0xf963bdbe8BA2aABBB3190fF2268F3d833393ab71,
            poolManager: 0x498581fF718922c3f8e6A244956aF099B2652b2b,
            tokenJar: 0x9bD25e67bF390437C8fAF480AC735a27BcF6168c,
            aggVolatileFee: 300,
            aggStableFee: 100
        });
    }

    function _optimism() internal view returns (DestChain memory) {
        return DestChain({
            name: "OP Mainnet",
            rpcEnv: "OPTIMISM_RPC_URL",
            forkBlock: vm.envOr("OPTIMISM_FORK_BLOCK", OPTIMISM_FORK_BLOCK),
            chainId: 10,
            adapter: 0xd85393784234fB2ee4f077867A8B78E1aD4cE56B,
            receiver: OPTIMISM_CROSS_CHAIN_ACCOUNT,
            oldPolicy: 0x13d9D19802660b8167B3c84C1fcDCD0163672eB8,
            poolManager: 0x9a13F98Cb987694C9F086b1F5eB990EeA8264Ec3,
            tokenJar: 0xb13285DF724ea75f3f1E9912010B7e491dCd5EE3,
            aggVolatileFee: 1000,
            aggStableFee: 300
        });
    }

    function _bnb() internal view returns (DestChain memory) {
        return DestChain({
            name: "BNB Chain",
            rpcEnv: "BNB_RPC_URL",
            forkBlock: vm.envOr("BNB_FORK_BLOCK", BNB_FORK_BLOCK),
            chainId: 56,
            adapter: 0x66276D2e80784180E4B9b859e4327b9C5646B87c,
            receiver: BNB_WORMHOLE_RECEIVER,
            oldPolicy: 0x020B1Ad79037f02feC357Ec4601fFbe5f7ED6872,
            poolManager: 0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF,
            tokenJar: 0xc6Ae6373CEcc9e595A6C8b9fe581925a8c84f70A,
            aggVolatileFee: 1000,
            aggStableFee: 300
        });
    }

    function _polygon() internal view returns (DestChain memory) {
        return DestChain({
            name: "Polygon",
            rpcEnv: "POLYGON_RPC_URL",
            forkBlock: vm.envOr("POLYGON_FORK_BLOCK", POLYGON_FORK_BLOCK),
            chainId: 137,
            adapter: 0x59e84309Afa65F084F9c03668583d231afB12cc6,
            receiver: POLYGON_ETHEREUM_PROXY,
            oldPolicy: 0x600c29d3Ce95Ce503FAb43753cbcb5Fa87EE6093,
            poolManager: 0x67366782805870060151383F4BbFF9daB53e5cD6,
            tokenJar: 0xc6Ae6373CEcc9e595A6C8b9fe581925a8c84f70A,
            aggVolatileFee: 1000,
            aggStableFee: 300
        });
    }

    function _robinhood() internal view returns (DestChain memory) {
        return DestChain({
            name: "Robinhood Chain",
            rpcEnv: "ROBINHOOD_RPC_URL",
            forkBlock: vm.envOr("ROBINHOOD_FORK_BLOCK", ROBINHOOD_FORK_BLOCK),
            chainId: 4663,
            adapter: 0x6d0009504D129CF5002Dba61D9Ae8575AA79314c,
            receiver: ALIASED_TIMELOCK,
            oldPolicy: 0x6ee984309ba26c224f12Bb85D6F7f3C019483DFc,
            poolManager: 0x8366a39CC670B4001A1121B8F6A443A643e40951,
            tokenJar: 0x2aC03e14Cfe755426DaAEe0a4994184Ce81482F8,
            aggVolatileFee: 1000,
            aggStableFee: 300
        });
    }

    function _arc() internal view returns (DestChain memory) {
        return DestChain({
            name: "Arc",
            rpcEnv: "ARC_RPC_URL",
            forkBlock: vm.envOr("ARC_FORK_BLOCK", ARC_FORK_BLOCK),
            chainId: 5042,
            adapter: 0x2f2bd3F43880b9644211f16d861b0672aaB23782,
            receiver: ARC_WORMHOLE_RECEIVER,
            oldPolicy: 0x9671B518dA771c5c73d8115b3800FA7653a72015,
            poolManager: 0x8366a39CC670B4001A1121B8F6A443A643e40951,
            tokenJar: 0xfd39ac616e630e9db03EFB2c9a4Fe63eDB949233,
            aggVolatileFee: 1000,
            aggStableFee: 300
        });
    }

    // ---------------------------------------------------------------- chain data from the deployment events
    function _assignments(uint256 chainId) internal pure returns (address[] memory hooks, address[] memory rulesets) {
        if (chainId == 42_161) {
            hooks = new address[](12);
            rulesets = new address[](12);
            (hooks[0], rulesets[0]) = (0x772d41Ff3325b5457be90cD79f0dD5C56Be12888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0xbf95f98A4b1fDFfA1f745FB1601da33C0CAe2888, AGGREGATOR_RULESET);
            (hooks[2], rulesets[2]) = (0x08F1F30bC37ce96Ef8370d0cc7f550e3cAfc2888, AGGREGATOR_RULESET);
            (hooks[3], rulesets[3]) = (0x3336B2BfC1Fc2edd5d0c34ABeAaFab379C742888, AGGREGATOR_RULESET);
            (hooks[4], rulesets[4]) = (0x447dbFe074DE6853c850761117d16a6502552888, AGGREGATOR_RULESET);
            (hooks[5], rulesets[5]) = (0x55c876e311cDb008fA5de5B3d3e38584fA8C2888, AGGREGATOR_RULESET);
            (hooks[6], rulesets[6]) = (0x8b4A18D2dA4bFf77De8E49CA1543dDFba01a2888, AGGREGATOR_RULESET);
            (hooks[7], rulesets[7]) = (0xc4f2bE5a31697DCBc7c7FAA0d6BDFaf2b57D2888, AGGREGATOR_RULESET);
            (hooks[8], rulesets[8]) = (0x630e9CaC0ffF557Bd3A01DAa111ed253c771Bcc0, STABLE_PAIR_RULESET);
            (hooks[9], rulesets[9]) = (0x18608AD558dcD233F7854242bbAef73988Bee000, HOOKLESS_RULESET);
            (hooks[10], rulesets[10]) = (0x8Af0775a70Cc94D71DFc0fE809435e833F2Fe000, HOOKLESS_RULESET);
            (hooks[11], rulesets[11]) = (0xc80f3f4497CD9ae41bf8cB5C8809620182B6E000, HOOKLESS_RULESET);
        }
        if (chainId == 8453) {
            hooks = new address[](64);
            rulesets = new address[](64);
            (hooks[0], rulesets[0]) = (0x9388fcCc70A90e268dbe8a4FbC5E7024EbF86888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0xa17Be220BFb2325482b32E5C6e3d7cF2b7702888, AGGREGATOR_RULESET);
            (hooks[2], rulesets[2]) = (0xA1C07422Cf2074b493ec756e38C52525aba82888, AGGREGATOR_RULESET);
            (hooks[3], rulesets[3]) = (0xa1d866042c0989570Cc35ce102C03d14184EE888, AGGREGATOR_RULESET);
            (hooks[4], rulesets[4]) = (0xA1dfe862f1111F5e9D466FD4D7297d7D4fA76888, AGGREGATOR_RULESET);
            (hooks[5], rulesets[5]) = (0xa2f810C4cA8ADAdAe2d383DdCb6c95a8D1fA2888, AGGREGATOR_RULESET);
            (hooks[6], rulesets[6]) = (0x672fB1c038f2061EFE8354db873ADdc87d122888, AGGREGATOR_RULESET);
            (hooks[7], rulesets[7]) = (0x0F4EeA3d7083Ea9C1338B7916a3754FB1f782888, AGGREGATOR_RULESET);
            (hooks[8], rulesets[8]) = (0xDA12F29649D9678Ad074beF1a3F171FE890b2888, AGGREGATOR_RULESET);
            (hooks[9], rulesets[9]) = (0xeb9b1163B1EB51B00f53A6b2133430bd42832888, AGGREGATOR_RULESET);
            (hooks[10], rulesets[10]) = (0x8988e4E30cE25d1fa459399972E13828C5842888, AGGREGATOR_RULESET);
            (hooks[11], rulesets[11]) = (0xA83A79b6f22868f440d33a011c21Bd5e0C2f2888, AGGREGATOR_RULESET);
            (hooks[12], rulesets[12]) = (0x146745D9Bb065a93A5428DEF98da247e942d2888, AGGREGATOR_RULESET);
            (hooks[13], rulesets[13]) = (0x75340154bf95f1C9F7C57CF71aAD9e8D42002888, AGGREGATOR_RULESET);
            (hooks[14], rulesets[14]) = (0x8c3c4BA60a8608e8786A09b2F1DF4715bD0A2888, AGGREGATOR_RULESET);
            (hooks[15], rulesets[15]) = (0xc322703f9b3a6f6ef75C5ca40288bbDe5c272888, AGGREGATOR_RULESET);
            (hooks[16], rulesets[16]) = (0xDb99568CF93f6114f1Eb4888fF6e0239B05B2888, AGGREGATOR_RULESET);
            (hooks[17], rulesets[17]) = (0xc7A9205A50C170034B4d9ef0C64Ce73F2A802888, AGGREGATOR_RULESET);
            (hooks[18], rulesets[18]) = (0xcFD0f7c0c53D3f6e25Cdb9e33c84bd40DD6b2888, AGGREGATOR_RULESET);
            (hooks[19], rulesets[19]) = (0x2e6042954ce40591be1d4E498b11c14e77Ba2888, AGGREGATOR_RULESET);
            (hooks[20], rulesets[20]) = (0x65DB2133F66fa8A30371a8afda1FFeD175122888, AGGREGATOR_RULESET);
            (hooks[21], rulesets[21]) = (0x3D6389e9f02afe379763b83aB619585c83582888, AGGREGATOR_RULESET);
            (hooks[22], rulesets[22]) = (0x765CF0D0B8f523DBBAb8b00a4D66E45fca842888, AGGREGATOR_RULESET);
            (hooks[23], rulesets[23]) = (0xF2d8902A0c2735ADb7437925F06FBF4E21152888, AGGREGATOR_RULESET);
            (hooks[24], rulesets[24]) = (0xFE0FA22Ee5D0B60acDA3D226Bd1aDB7312c62888, AGGREGATOR_RULESET);
            (hooks[25], rulesets[25]) = (0x81FAF86E7D9d6597dFdF1601A754083456922888, AGGREGATOR_RULESET);
            (hooks[26], rulesets[26]) = (0xe593B1c1AE975d564f79cB0250738c4B80a92888, AGGREGATOR_RULESET);
            (hooks[27], rulesets[27]) = (0x30F2139EF23b8DC213bD5998D3687c2D509d2888, AGGREGATOR_RULESET);
            (hooks[28], rulesets[28]) = (0x33C6c694ea499C4FA63e04EA6D2110343C9f2888, AGGREGATOR_RULESET);
            (hooks[29], rulesets[29]) = (0x3511496e7e9d900eCD71cA77f1f36133A5192888, AGGREGATOR_RULESET);
            (hooks[30], rulesets[30]) = (0xA17c50D33514a6864aC3C3BFa7994976B0D92888, AGGREGATOR_RULESET);
            (hooks[31], rulesets[31]) = (0xca6053b5f20740e505F31E50039cf8ef6fb72888, AGGREGATOR_RULESET);
            (hooks[32], rulesets[32]) = (0x081f55861B08EDa8a3e13a89E026D9127F842888, AGGREGATOR_RULESET);
            (hooks[33], rulesets[33]) = (0x0e6917480B51c18c49e315d53Aa5B7b9dd1AE0CC, AGGREGATOR_RULESET);
            (hooks[34], rulesets[34]) = (0x11F6db41d793079350a02A06E378AAE76487a0cc, AGGREGATOR_RULESET);
            (hooks[35], rulesets[35]) = (0x181Dd61311Fe431FA794b0A1A177d9f0fd5a20Cc, AGGREGATOR_RULESET);
            (hooks[36], rulesets[36]) = (0x1A35d13AE02a834E9b35A98cA1b9C87b30d72888, AGGREGATOR_RULESET);
            (hooks[37], rulesets[37]) = (0x2Fbbbf421115A7ad0e839B16E55ca8757c98e0CC, AGGREGATOR_RULESET);
            (hooks[38], rulesets[38]) = (0x3994497D9c9FA5D9c47e67D1e8Dc38C7eF2Fe0cC, AGGREGATOR_RULESET);
            (hooks[39], rulesets[39]) = (0x48A011cB654327C3209c00110832190a364760cC, AGGREGATOR_RULESET);
            (hooks[40], rulesets[40]) = (0x6b5D44884E86C26a7C4c0B2ed8Dd1aF03451a0CC, AGGREGATOR_RULESET);
            (hooks[41], rulesets[41]) = (0x77132a6b5760651447DA262B1180430Ae84e2888, AGGREGATOR_RULESET);
            (hooks[42], rulesets[42]) = (0x968520de27Fb61bE8104fE8Dce67a9844bd860Cc, AGGREGATOR_RULESET);
            (hooks[43], rulesets[43]) = (0x9ABa9b393Ab17C0A2cfcdf168a03B30a44a3E0Cc, AGGREGATOR_RULESET);
            (hooks[44], rulesets[44]) = (0x9C91Eb3879c469a124a6ED6e95DFC485b7Dd60cc, AGGREGATOR_RULESET);
            (hooks[45], rulesets[45]) = (0xA27C837fFF49dB0089f639a5Ae2362c17F7b2888, AGGREGATOR_RULESET);
            (hooks[46], rulesets[46]) = (0xa5E6a2bc9EE39DF8d76664F6e479791CF18Ca0cc, AGGREGATOR_RULESET);
            (hooks[47], rulesets[47]) = (0xAF07116F1892c5faE4B55234A57ea20CF4e960Cc, AGGREGATOR_RULESET);
            (hooks[48], rulesets[48]) = (0xB23F731949145E158E656e1Abe128c5e617A6888, AGGREGATOR_RULESET);
            (hooks[49], rulesets[49]) = (0xd78039101a4c8f94eF5dfec58033Cc074F46e0cc, AGGREGATOR_RULESET);
            (hooks[50], rulesets[50]) = (0x34385dD739FE5464892BF0bA4CC42492804dA000, HOOKLESS_RULESET);
            (hooks[51], rulesets[51]) = (0x5bB4bAfafEc57BEd50D864AAA9D1ef992611e000, HOOKLESS_RULESET);
            (hooks[52], rulesets[52]) = (0xeA9346e83952840E69Beb36Df365C4e68DE0E080, HOOKLESS_RULESET);
            (hooks[53], rulesets[53]) = (0x7d49B7eEDF2d4a9812465C770d05b8b78a68a000, HOOKLESS_RULESET);
            (hooks[54], rulesets[54]) = (0xD2A6B3D80564512E1579A855F31f0b03acf5a000, HOOKLESS_RULESET);
            (hooks[55], rulesets[55]) = (0x0b8fBFa9861Af89D7D2cf2e55F61Cee982a22080, HOOKLESS_RULESET);
            (hooks[56], rulesets[56]) = (0x5cA33D75Df69c4F46093b7eb7F0f6dacAcE62080, HOOKLESS_RULESET);
            (hooks[57], rulesets[57]) = (0x2934140DcF6ca98eEd60E8e31d3816d038F92080, HOOKLESS_RULESET);
            (hooks[58], rulesets[58]) = (0xf10124B01E9fa88b0a2eF3fA95a53B3310446000, HOOKLESS_RULESET);
            (hooks[59], rulesets[59]) = (0xeB09e10D38E785b156213778aC4E712273966000, HOOKLESS_RULESET);
            (hooks[60], rulesets[60]) = (0x5A1398db593Da3D808a680446aC92F8965486000, HOOKLESS_RULESET);
            (hooks[61], rulesets[61]) = (0x04e08A08bAb77b389E970A65d91fBA8bF4EF6080, HOOKLESS_RULESET);
            (hooks[62], rulesets[62]) = (0x167f77c0d015414F65bf3DDE7198922C399E2080, HOOKLESS_RULESET);
            (hooks[63], rulesets[63]) = (0xCed494A8Cc54d593Dbc7bdc6F4C61a948C932080, HOOKLESS_RULESET);
        }
        if (chainId == 10) {
            hooks = new address[](7);
            rulesets = new address[](7);
            (hooks[0], rulesets[0]) = (0x77181D2d7B3b116Bb4bdF8c897416A28b9412888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0x0Cb1c425aba82507aDb89C067E7646C52fA02888, AGGREGATOR_RULESET);
            (hooks[2], rulesets[2]) = (0x41EF917128875F75Da696a31654440d05D322888, AGGREGATOR_RULESET);
            (hooks[3], rulesets[3]) = (0x05890f258EAd5Ed8de9F9d5C6CDd2e9ddDAf2888, AGGREGATOR_RULESET);
            (hooks[4], rulesets[4]) = (0x75A27d161b7C66695619A93CDD05ED7ad1DC2888, AGGREGATOR_RULESET);
            (hooks[5], rulesets[5]) = (0xB293c0fDc22051486FA19578d313F380b2eb2888, AGGREGATOR_RULESET);
            (hooks[6], rulesets[6]) = (0xdCB0c5Ed62e12e5A39aCBF710FdF6dCd75Ec2888, AGGREGATOR_RULESET);
        }
        if (chainId == 56) {
            hooks = new address[](42);
            rulesets = new address[](42);
            (hooks[0], rulesets[0]) = (0x777FC99B67EecBAB36F98aAEF5A2052dAFDc2888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0xB807c6B295A8d548F49419A75292218F4E8A2888, AGGREGATOR_RULESET);
            (hooks[2], rulesets[2]) = (0x497cabf1FB044BaA0E4Fa9ac9fAAa60Db4982888, AGGREGATOR_RULESET);
            (hooks[3], rulesets[3]) = (0x62F2E1067207b5E3c90368b1eAf4b3280bfe2888, AGGREGATOR_RULESET);
            (hooks[4], rulesets[4]) = (0x774791c6557d3cE1FcDDc8f29D8a8F5f945C2888, AGGREGATOR_RULESET);
            (hooks[5], rulesets[5]) = (0xa2f810C4cA8ADAdAe2d383DdCb6c95a8D1fA2888, AGGREGATOR_RULESET);
            (hooks[6], rulesets[6]) = (0xda546CCfe17c5f825E26b9797B4A02177d6D2888, AGGREGATOR_RULESET);
            (hooks[7], rulesets[7]) = (0x017Dce7A574cF8868F145b800507d8A824832888, AGGREGATOR_RULESET);
            (hooks[8], rulesets[8]) = (0x9778000C0F727153705Bb86a266319Eefea72888, AGGREGATOR_RULESET);
            (hooks[9], rulesets[9]) = (0xf21E605Bd3FeE79540FCe66d5Ddef80297ae2888, AGGREGATOR_RULESET);
            (hooks[10], rulesets[10]) = (0xEB3363299643Ae0306a7F0bD9f8539Af899b2888, AGGREGATOR_RULESET);
            (hooks[11], rulesets[11]) = (0xc01a31b2dAaE872dF9049EB188aa3Db887732888, AGGREGATOR_RULESET);
            (hooks[12], rulesets[12]) = (0x48F310cEE1eC5F162EC78C8C3441f44eC0FD2888, AGGREGATOR_RULESET);
            (hooks[13], rulesets[13]) = (0x6E08FD64461eaFE370FBf806d3336b45a1C22888, AGGREGATOR_RULESET);
            (hooks[14], rulesets[14]) = (0x4a64b02981C8752B22C67a507c17bBe463022888, AGGREGATOR_RULESET);
            (hooks[15], rulesets[15]) = (0x840eC328202BD4Cc7787dCaCcb4eE51e4F022888, AGGREGATOR_RULESET);
            (hooks[16], rulesets[16]) = (0x1c7F95144584e8b75e2FA45A6aFF861f30862888, AGGREGATOR_RULESET);
            (hooks[17], rulesets[17]) = (0x805d44918036342DA226F8796406fB32fF8d2888, AGGREGATOR_RULESET);
            (hooks[18], rulesets[18]) = (0x37CD72fabF04D02879392b1293Da26aB548d2888, AGGREGATOR_RULESET);
            (hooks[19], rulesets[19]) = (0x8e3F17d202d710238a05f1C149Ea7B379D572888, AGGREGATOR_RULESET);
            (hooks[20], rulesets[20]) = (0x41691981ca3a53EE3e714f2a316CDAB831C12888, AGGREGATOR_RULESET);
            (hooks[21], rulesets[21]) = (0x3282e47EeB9424658aB9942714Ca25A5ad532888, AGGREGATOR_RULESET);
            (hooks[22], rulesets[22]) = (0x721c08af7dc06983f4a2440C873977A178FC2888, AGGREGATOR_RULESET);
            (hooks[23], rulesets[23]) = (0xEbAFA9a3F98d354eBaF613F86D0AC8a8F1f62888, AGGREGATOR_RULESET);
            (hooks[24], rulesets[24]) = (0xB118568973c34F57a769C187c0c265f553b82888, AGGREGATOR_RULESET);
            (hooks[25], rulesets[25]) = (0xc7DC3d98902844e7342245F7597d0770E6fc2888, AGGREGATOR_RULESET);
            (hooks[26], rulesets[26]) = (0x0845Bec3885bAb13f1713E2774F33495c0832888, AGGREGATOR_RULESET);
            (hooks[27], rulesets[27]) = (0x9c573FC0d01F529102c6674a5b9418E29eD92888, AGGREGATOR_RULESET);
            (hooks[28], rulesets[28]) = (0xe54c01294190b828F9DB55D09C03E8DA04792888, AGGREGATOR_RULESET);
            (hooks[29], rulesets[29]) = (0x1dBCc83C4b673757ab3289f52b4a2F27E3E82888, AGGREGATOR_RULESET);
            (hooks[30], rulesets[30]) = (0xCDBeD707AD4008aCaFef357310585B02B9042888, AGGREGATOR_RULESET);
            (hooks[31], rulesets[31]) = (0x0aBBD851F263AfDbcB6e40034F1cA76008272888, AGGREGATOR_RULESET);
            (hooks[32], rulesets[32]) = (0xA406cde478471a6620355070763932A6F3822888, AGGREGATOR_RULESET);
            (hooks[33], rulesets[33]) = (0xa8C790E5ee172a16d33b29485EaB275eA4E62888, AGGREGATOR_RULESET);
            (hooks[34], rulesets[34]) = (0xbeEE6F21E86615B5F807DBaa03E6C6b47EbA2888, AGGREGATOR_RULESET);
            (hooks[35], rulesets[35]) = (0xC51A7571F0F2f4Fcc9Df3b1fCBf8472251832888, AGGREGATOR_RULESET);
            (hooks[36], rulesets[36]) = (0xd0C114bdC61ff24CaF83b16EA170a6D271102888, AGGREGATOR_RULESET);
            (hooks[37], rulesets[37]) = (0x355201E25E29A47812F745399C5fb64585772888, AGGREGATOR_RULESET);
            (hooks[38], rulesets[38]) = (0x57c70DF2C70DC61E6595b965A10c731fA2c32888, AGGREGATOR_RULESET);
            (hooks[39], rulesets[39]) = (0x85A1DEcf96096c8D1d74238Ed95C060de90c2888, AGGREGATOR_RULESET);
            (hooks[40], rulesets[40]) = (0x8FBDCBb63F1DbB846297888Cdef6a834329E2888, AGGREGATOR_RULESET);
            (hooks[41], rulesets[41]) = (0xe4120eF878BB5d271A0aadB78717430ad9a82888, AGGREGATOR_RULESET);
        }
        if (chainId == 137) {
            hooks = new address[](10);
            rulesets = new address[](10);
            (hooks[0], rulesets[0]) = (0x77D1BdAaa32572D5Ea301dabE6AEe8C03e162888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0xa2f810C4cA8ADAdAe2d383DdCb6c95a8D1fA2888, AGGREGATOR_RULESET);
            (hooks[2], rulesets[2]) = (0x007dFD3Aa3C72eA427dfE6c655F247A9F9E72888, AGGREGATOR_RULESET);
            (hooks[3], rulesets[3]) = (0xF6E170d6ea82C005E90c101e65A57784Be072888, AGGREGATOR_RULESET);
            (hooks[4], rulesets[4]) = (0xBaB3aE70F7dE795d3f658Bd5Cc226Bab3B5F2888, AGGREGATOR_RULESET);
            (hooks[5], rulesets[5]) = (0x059A8a6781a59a3a5460ab52282cB1221e952888, AGGREGATOR_RULESET);
            (hooks[6], rulesets[6]) = (0x2FD2d6C11c678b64B3Fd3a6aCb49818B24452888, AGGREGATOR_RULESET);
            (hooks[7], rulesets[7]) = (0x8ad0bDCFB87E9afF669BF6C35fC71a9383222888, AGGREGATOR_RULESET);
            (hooks[8], rulesets[8]) = (0x2fD553a4A79c9EDf8bF54d4B15796aD630e72888, AGGREGATOR_RULESET);
            (hooks[9], rulesets[9]) = (0x5a27034F02EDfc9d8e8B675d97Bd94417AE82888, AGGREGATOR_RULESET);
        }
        if (chainId == 4663) {
            hooks = new address[](32);
            rulesets = new address[](32);
            (hooks[0], rulesets[0]) = (0x42A3DdB687c33b3D469f58dD5CFc7CD8479C2888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0xA117C4f25474b1283345E4DF8D88b9aeC4F62888, AGGREGATOR_RULESET);
            (hooks[2], rulesets[2]) = (0xA13FCD837a155DE23d916A4a60B5949e85Fa2888, AGGREGATOR_RULESET);
            (hooks[3], rulesets[3]) = (0xA1AD09c98710d2C709e3bea03708823255312888, AGGREGATOR_RULESET);
            (hooks[4], rulesets[4]) = (0x4961c71F743bCCe24f8bc63DD7aDd90520082888, AGGREGATOR_RULESET);
            (hooks[5], rulesets[5]) = (0x1cB03602321F725ED7C4F095f4C529dEC9B62888, AGGREGATOR_RULESET);
            (hooks[6], rulesets[6]) = (0xC4B26BC00a390DFEF6eE8aC6142404C0E9B12888, AGGREGATOR_RULESET);
            (hooks[7], rulesets[7]) = (0xeA9b8360C6fC5517f0c962559F93ECe777eC2888, AGGREGATOR_RULESET);
            (hooks[8], rulesets[8]) = (0x27e9de9429Fb6Ee41C61eE408A17A1f31cD52888, AGGREGATOR_RULESET);
            (hooks[9], rulesets[9]) = (0x24EC86f7DBD77B885F51266e063f9399f66C2888, AGGREGATOR_RULESET);
            (hooks[10], rulesets[10]) = (0xd440631125b9430DCd55Bc8A4eaDa6F1A4DE2888, AGGREGATOR_RULESET);
            (hooks[11], rulesets[11]) = (0x6637A8282B49795647205A9dA2A4D93657062888, AGGREGATOR_RULESET);
            (hooks[12], rulesets[12]) = (0x694E2c1E9e4cb793710b56D8318Eff3365952888, AGGREGATOR_RULESET);
            (hooks[13], rulesets[13]) = (0xb091eC27074C7a0C1bA896C063cc677F89202888, AGGREGATOR_RULESET);
            (hooks[14], rulesets[14]) = (0x183741cf69dd1B4B9fc9DD191Bf3bf123F8ca888, AGGREGATOR_RULESET);
            (hooks[15], rulesets[15]) = (0x2AC29f18B22a12917D4653406B0D2Fe7B592A888, AGGREGATOR_RULESET);
            (hooks[16], rulesets[16]) = (0x6b5D44884E86C26a7C4c0B2ed8Dd1aF03451a0CC, AGGREGATOR_RULESET);
            (hooks[17], rulesets[17]) = (0x6dD4306e27B86f29eF973689B4fd46299d02E0cC, AGGREGATOR_RULESET);
            (hooks[18], rulesets[18]) = (0xa1eCFcE1b6420e72EA5103b45D48B90Dcaa420CC, AGGREGATOR_RULESET);
            (hooks[19], rulesets[19]) = (0xA1f9CDa5fB5c662eA7712302e3aB7BDAAcd92888, AGGREGATOR_RULESET);
            (hooks[20], rulesets[20]) = (0xd11758Ec960e365Df35E3790b172B25c708A6888, AGGREGATOR_RULESET);
            (hooks[21], rulesets[21]) = (0xE1586DCDDab7a1ccF0274652872d44a9BC9be888, AGGREGATOR_RULESET);
            (hooks[22], rulesets[22]) = (0xd061f665d1c4816787FCeAa168FA66c59d3Abcc0, STABLE_PAIR_RULESET);
            (hooks[23], rulesets[23]) = (0x987E330F00B79864a07FE81dFaC344D0078ABCC0, VOLATILE_PAIR_RULESET);
            (hooks[24], rulesets[24]) = (0x05d552391067389EE44fec3924157ed33F976000, HOOKLESS_RULESET);
            (hooks[25], rulesets[25]) = (0x095e38a2135aeBcfFa98A5B6911591937f912000, HOOKLESS_RULESET);
            (hooks[26], rulesets[26]) = (0xD462a559337859369EF271814851A18F496ba000, HOOKLESS_RULESET);
            (hooks[27], rulesets[27]) = (0x4cf52Ece1Afede89A3Ec1CCfF5607D9523A6F840, HOOKLESS_RULESET);
            (hooks[28], rulesets[28]) = (0x45b31e4EBce893F2D95cc1Cd17BddEcfee08E000, HOOKLESS_RULESET);
            (hooks[29], rulesets[29]) = (0xbd0cd30E33B8026D49Dc6d2Bd9ccbc72d6082000, HOOKLESS_RULESET);
            (hooks[30], rulesets[30]) = (0xbf1aB81f7d534b2CC0Da76fcf4d541322bB0e000, HOOKLESS_RULESET);
            (hooks[31], rulesets[31]) = (0x5fB5229FBA341dFE5a7e6A14d4809D6Cf887a000, HOOKLESS_RULESET);
        }
        if (chainId == 5042) {
            hooks = new address[](4);
            rulesets = new address[](4);
            (hooks[0], rulesets[0]) = (0x0bF6BD200bB39dF2D85578D1725e3F40d6682888, AGGREGATOR_RULESET);
            (hooks[1], rulesets[1]) = (0x542BCDA1015485ef0B1cD11B835DC58DF5102000, HOOKLESS_RULESET);
            (hooks[2], rulesets[2]) = (0x0A2Bf52DA5D72fd1B1cDB21ABd4Bd8672b512000, HOOKLESS_RULESET);
            (hooks[3], rulesets[3]) = (0xe9f36bcc222a6d2e459529D787f8c060d543A000, HOOKLESS_RULESET);
        }
    }

    function _currencyIds(uint256 chainId) internal pure returns (address[] memory currencies, bytes32[] memory ids) {
        if (chainId == 42_161) {
            currencies = new address[](19);
            ids = new bytes32[](19);
            (currencies[0], ids[0]) = (0x2297aEbD383787A160DD0d9F71508148769342E3, bytes32("BTC"));
            (currencies[1], ids[1]) = (0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f, bytes32("BTC"));
            (currencies[2], ids[2]) = (0x6c84a8f1c29108F47a79964b5Fe888D4f4D0dE40, bytes32("BTC"));
            (currencies[3], ids[3]) = (0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf, bytes32("BTC"));
            (currencies[4], ids[4]) = (0x0A1a1A107E45b7Ced86833863f482BC5f4ed82EF, bytes32("USD"));
            (currencies[5], ids[5]) = (0x0B2b2B2076d95dda7817e785989fE353fe955ef9, bytes32("USD"));
            (currencies[6], ids[6]) = (0x17FC002b466eEc40DaE837Fc4bE5c67993ddBd6F, bytes32("USD"));
            (currencies[7], ids[7]) = (0x211Cc4DD073734dA055fbF44a2b4667d5E5fE5d2, bytes32("USD"));
            (currencies[8], ids[8]) = (0x41CA7586cC1311807B4605fBB748a3B8862b42b5, bytes32("USD"));
            (currencies[9], ids[9]) = (0x46850aD61C2B7d64d08c9C754F45254596696984, bytes32("USD"));
            (currencies[10], ids[10]) = (0x498Bf2B1e120FeD3ad3D42EA2165E9b73f99C1e5, bytes32("USD"));
            (currencies[11], ids[11]) = (0x4D15a3A2286D883AF0AA1B3f21367843FAc63E07, bytes32("USD"));
            (currencies[12], ids[12]) = (0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34, bytes32("USD"));
            (currencies[13], ids[13]) = (0x7dfF72693f6A4149b17e7C6314655f6A9F7c8B33, bytes32("USD"));
            (currencies[14], ids[14]) = (0xaf88d065e77c8cC2239327C5EDb3A432268e5831, bytes32("USD"));
            (currencies[15], ids[15]) = (0xDA10009cBd5D07dd0CeCc66161FC93D7c9000da1, bytes32("USD"));
            (currencies[16], ids[16]) = (0xEB466342C4d449BC9f53A865D5Cb90586f405215, bytes32("USD"));
            (currencies[17], ids[17]) = (0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9, bytes32("USD"));
            (currencies[18], ids[18]) = (0xFF970A61A04b1cA14834A43f5dE4533eBDDB5CC8, bytes32("USD"));
        }
        if (chainId == 8453) {
            currencies = new address[](51);
            ids = new bytes32[](51);
            (currencies[0], ids[0]) = (0x0555E30da8f98308EdB960aa94C0Db47230d2B9c, bytes32("BTC"));
            (currencies[1], ids[1]) = (0x236aa50979D5f3De3Bd1Eeb40E81137F22ab794b, bytes32("BTC"));
            (currencies[2], ids[2]) = (0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf, bytes32("BTC"));
            (currencies[3], ids[3]) = (0xecAc9C5F704e954931349Da37F60E39f515c11c1, bytes32("BTC"));
            (currencies[4], ids[4]) = (address(0), bytes32("ETH"));
            (currencies[5], ids[5]) = (0x000000000D564D5be76f7f0d28fE52605afC7Cf8, bytes32("ETH"));
            (currencies[6], ids[6]) = (0x04C0599Ae5A44757c0af6F9eC3b93da8976c150A, bytes32("ETH"));
            (currencies[7], ids[7]) = (0x2416092f143378750bb29b79eD961ab195CcEea5, bytes32("ETH"));
            (currencies[8], ids[8]) = (0x2Ae3F1Ec7F1F5012CFEab0185bfc7aa3cf0DEc22, bytes32("ETH"));
            (currencies[9], ids[9]) = (0x4200000000000000000000000000000000000006, bytes32("ETH"));
            (currencies[10], ids[10]) = (0x7Ba6F01772924a82D9626c126347A28299E98c98, bytes32("ETH"));
            (currencies[11], ids[11]) = (0xB6fe221Fe9EeF5aBa221c348bA20A1Bf5e73624c, bytes32("ETH"));
            (currencies[12], ids[12]) = (0xc1CBa3fCea344f92D9239c08C0568f6F2F0ee452, bytes32("ETH"));
            (currencies[13], ids[13]) = (0xCb327b99fF831bF8223cCEd12B1338FF3aA322Ff, bytes32("ETH"));
            (currencies[14], ids[14]) = (0xDBFeFD2e8460a6Ee4955A68582F85708BAEA60A3, bytes32("ETH"));
            (currencies[15], ids[15]) = (0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42, bytes32("EUR"));
            (currencies[16], ids[16]) = (0x4154550f4Db74Dc38d1FE98e1F3F28ed6daD627d, bytes32("EUR"));
            (currencies[17], ids[17]) = (0xe904AEA5E1b110c9174728fA2efFc8aeD19E98Ef, bytes32("GOLD"));
            (currencies[18], ids[18]) = (0xe908475f8Beb7A138B0dc6eb5A05cb27068ffB9A, bytes32("GOLD"));
            (currencies[19], ids[19]) = (0xAc3FE22294beaED9d1FD752323a6d06D12Ff3098, bytes32("GOLD"));
            (currencies[20], ids[20]) = (0x88Fb150BDc53A65fe94Dea0c9BA0a6dAf8C6e196, bytes32("LINK"));
            (currencies[21], ids[21]) = (0x311935Cd80B76769bF2ecC9D8Ab7635b2139cf82, bytes32("SOL"));
            (currencies[22], ids[22]) = (0x97bE14Dd8f994A5364573BC035D85309E7CB34de, bytes32("SOL"));
            (currencies[23], ids[23]) = (0x9B8Df6E244526ab5F6e6400d331DB28C8fdDdb55, bytes32("SOL"));
            (currencies[24], ids[24]) = (0x04D5ddf5f3a8939889F11E97f8c4BB48317F1938, bytes32("USD"));
            (currencies[25], ids[25]) = (0x0A1a1A107E45b7Ced86833863f482BC5f4ed82EF, bytes32("USD"));
            (currencies[26], ids[26]) = (0x1217BfE6c773EEC6cc4A38b5Dc45B92292B6E189, bytes32("USD"));
            (currencies[27], ids[27]) = (0x14913815bCFDE78BAeAd2111F463D038Ac9C2949, bytes32("USD"));
            (currencies[28], ids[28]) = (0x3a46ed8FCeb6eF1ADA2E4600A522AE7e24D2Ed18, bytes32("USD"));
            (currencies[29], ids[29]) = (0x417Ac0e078398C154EdFadD9Ef675d30Be60Af93, bytes32("USD"));
            (currencies[30], ids[30]) = (0x4621b7A9c75199271F773Ebd9A499dbd165c3191, bytes32("USD"));
            (currencies[31], ids[31]) = (0x4F604735c1cF31399C6E711D5962b2B3E0225AD3, bytes32("USD"));
            (currencies[32], ids[32]) = (0x50c5725949A6F0c72E6C4a641F24049A917DB0Cb, bytes32("USD"));
            (currencies[33], ids[33]) = (0x526728DBc96689597F85ae4cd716d4f7fCcBAE9d, bytes32("USD"));
            (currencies[34], ids[34]) = (0x55380fe7A1910dFf29A47B622057ab4139DA42C5, bytes32("USD"));
            (currencies[35], ids[35]) = (0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34, bytes32("USD"));
            (currencies[36], ids[36]) = (0x646A737B9B6024e49f5908762B3fF73e65B5160c, bytes32("USD"));
            (currencies[37], ids[37]) = (0x660975730059246A68521a3e2FBD4740173100f5, bytes32("USD"));
            (currencies[38], ids[38]) = (0x6Bb7a212910682DCFdbd5BCBb3e28FB4E8da10Ee, bytes32("USD"));
            (currencies[39], ids[39]) = (0x820C137fa70C8691f0e44Dc420a5e53c168921Dc, bytes32("USD"));
            (currencies[40], ids[40]) = (0x8210c0634AB8f273806e4b7866E9Db353773c44B, bytes32("USD"));
            (currencies[41], ids[41]) = (0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913, bytes32("USD"));
            (currencies[42], ids[42]) = (0xCfA3Ef56d303AE4fAabA0592388F19d7C3399FB4, bytes32("USD"));
            (currencies[43], ids[43]) = (0xd9aAEc86B65D86f6A7B5B1b0c42FFA531710b6CA, bytes32("USD"));
            (currencies[44], ids[44]) = (0xdD468A1DDc392dcdbEf6db6e34E89AA338F9F186, bytes32("USD"));
            (currencies[45], ids[45]) = (0xe5020A6d073a794B6E7f05678707dE47986Fb0b6, bytes32("USD"));
            (currencies[46], ids[46]) = (0xEB466342C4d449BC9f53A865D5Cb90586f405215, bytes32("USD"));
            (currencies[47], ids[47]) = (0xfde4C96c8593536E31F229EA8f37b2ADa2699bb2, bytes32("USD"));
            (currencies[48], ids[48]) = (0xcb585250f852C6c6bf90434AB21A00f02833a4af, bytes32("XRP"));
            (currencies[49], ids[49]) = (0xCE6170EA245dC8D1f275A710a062b70f125F0110, bytes32("XRP"));
            (currencies[50], ids[50]) = (0x2615a94df961278DcbC41Fb0a54fEc5f10a693aE, bytes32("XRP"));
        }
        if (chainId == 10) {
            currencies = new address[](17);
            ids = new bytes32[](17);
            (currencies[0], ids[0]) = (0x657e8C867D8B37dCC18fA4Caead9C45EB088C642, bytes32("BTC"));
            (currencies[1], ids[1]) = (0x68f180fcCe6836688e9084f035309E29Bf0A2095, bytes32("BTC"));
            (currencies[2], ids[2]) = (0x6c84a8f1c29108F47a79964b5Fe888D4f4D0dE40, bytes32("BTC"));
            (currencies[3], ids[3]) = (0x01bFF41798a0BcF287b996046Ca68b395DbC1071, bytes32("USD"));
            (currencies[4], ids[4]) = (0x03569CC076654F82679C4BA2124D64774781B01D, bytes32("USD"));
            (currencies[5], ids[5]) = (0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85, bytes32("USD"));
            (currencies[6], ids[6]) = (0x1217BfE6c773EEC6cc4A38b5Dc45B92292B6E189, bytes32("USD"));
            (currencies[7], ids[7]) = (0x2E3D870790dC77A83DD1d18184Acc7439A53f475, bytes32("USD"));
            (currencies[8], ids[8]) = (0x4F604735c1cF31399C6E711D5962b2B3E0225AD3, bytes32("USD"));
            (currencies[9], ids[9]) = (0x7F5c764cBc14f9669B88837ca1490cCa17c31607, bytes32("USD"));
            (currencies[10], ids[10]) = (0x94b008aA00579c1307B0EF2c499aD98a8ce58e58, bytes32("USD"));
            (currencies[11], ids[11]) = (0x9dAbAE7274D28A45F0B65Bf8ED201A5731492ca0, bytes32("USD"));
            (currencies[12], ids[12]) = (0xc40F949F8a4e094D1b49a23ea9241D289B7b2819, bytes32("USD"));
            (currencies[13], ids[13]) = (0xC52D7F23a2e460248Db6eE192Cb23dD12bDDCbf6, bytes32("USD"));
            (currencies[14], ids[14]) = (0xCB8FA9a76b8e203D8C3797bF438d8FB81Ea3326A, bytes32("USD"));
            (currencies[15], ids[15]) = (0xDA10009cBd5D07dd0CeCc66161FC93D7c9000da1, bytes32("USD"));
            (currencies[16], ids[16]) = (0xEB466342C4d449BC9f53A865D5Cb90586f405215, bytes32("USD"));
        }
        if (chainId == 56) {
            currencies = new address[](21);
            ids = new bytes32[](21);
            (currencies[0], ids[0]) = (0x0555E30da8f98308EdB960aa94C0Db47230d2B9c, bytes32("BTC"));
            (currencies[1], ids[1]) = (0x4aae823a6a0b376De6A78e74eCC5b079d38cBCf7, bytes32("BTC"));
            (currencies[2], ids[2]) = (0x7130d2A12B9BCbFAe4f2634d864A1Ee1Ce3Ead9c, bytes32("BTC"));
            (currencies[3], ids[3]) = (0x0Bb150DFa86EA5d7742F07FEfCD8E8edA81D64eF, bytes32("USD"));
            (currencies[4], ids[4]) = (0x1AF3F329e8BE154074D8769D1FFa4eE058B1DBc3, bytes32("USD"));
            (currencies[5], ids[5]) = (0x40af3827F39D0EAcBF4A168f8D4ee67c121D11c9, bytes32("USD"));
            (currencies[6], ids[6]) = (0x4268B8F0B87b6Eae5d897996E6b845ddbD99Adf3, bytes32("USD"));
            (currencies[7], ids[7]) = (0x55d398326f99059fF775485246999027B3197955, bytes32("USD"));
            (currencies[8], ids[8]) = (0x5A110fC00474038f6c02E89C707D638602EA44B5, bytes32("USD"));
            (currencies[9], ids[9]) = (0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34, bytes32("USD"));
            (currencies[10], ids[10]) = (0x61a10E8556BEd032eA176330e7F17D6a12a10000, bytes32("USD"));
            (currencies[11], ids[11]) = (0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d, bytes32("USD"));
            (currencies[12], ids[12]) = (0x8d0D000Ee44948FC98c9B98A4FA4921476f08B0d, bytes32("USD"));
            (currencies[13], ids[13]) = (0x8E9d4cEa39299323FE8eda678cAD449718556c4e, bytes32("USD"));
            (currencies[14], ids[14]) = (0x90C97F71E18723b0Cf0dfa30ee176Ab653E89F40, bytes32("USD"));
            (currencies[15], ids[15]) = (0xaf44A1E76F56eE12ADBB7ba8acD3CbD474888122, bytes32("USD"));
            (currencies[16], ids[16]) = (0xb3b02E4A9Fb2bD28CC2ff97B0aB3F6B3Ec1eE9D2, bytes32("USD"));
            (currencies[17], ids[17]) = (0xc5f0f7b66764F6ec8C8Dff7BA683102295E16409, bytes32("USD"));
            (currencies[18], ids[18]) = (0xcE24439F2D9C6a2289F741120FE202248B666666, bytes32("USD"));
            (currencies[19], ids[19]) = (0xe9e7CEA3DedcA5984780Bafc599bD69ADd087D56, bytes32("USD"));
            (currencies[20], ids[20]) = (0xeA953eA6634d55dAC6697C436B1e81A679Db5882, bytes32("USD"));
        }
        if (chainId == 137) {
            currencies = new address[](14);
            ids = new bytes32[](14);
            (currencies[0], ids[0]) = (0x00000000eFE302BEAA2b3e6e1b18d08D69a9012a, bytes32("USD"));
            (currencies[1], ids[1]) = (0x104592a158490a9228070E0A8e5343B499e125D0, bytes32("USD"));
            (currencies[2], ids[2]) = (0x14913815bCFDE78BAeAd2111F463D038Ac9C2949, bytes32("USD"));
            (currencies[3], ids[3]) = (0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174, bytes32("USD"));
            (currencies[4], ids[4]) = (0x2e1AD108fF1D8C782fcBbB89AAd783aC49586756, bytes32("USD"));
            (currencies[5], ids[5]) = (0x3c499c542cEF5E3811e1192ce70d8cC03d5c3359, bytes32("USD"));
            (currencies[6], ids[6]) = (0x45c32fA6DF82ead1e2EF74d17b76547EDdFaFF89, bytes32("USD"));
            (currencies[7], ids[7]) = (0x750e4C4984a9e0f12978eA6742Bc1c5D248f40ed, bytes32("USD"));
            (currencies[8], ids[8]) = (0x80Eede496655FB9047dd39d9f418d5483ED600df, bytes32("USD"));
            (currencies[9], ids[9]) = (0x8f3Cf7ad23Cd3CaDbD9735AFf958023239c6A063, bytes32("USD"));
            (currencies[10], ids[10]) = (0x9C9e5fD8bbc25984B178FdCE6117Defa39d2db39, bytes32("USD"));
            (currencies[11], ids[11]) = (0xa3Fa99A148fA48D14Ed51d610c367C61876997F1, bytes32("USD"));
            (currencies[12], ids[12]) = (0xC011a7E12a19f7B1f670d46F03B03f3342E82DFB, bytes32("USD"));
            (currencies[13], ids[13]) = (0xc2132D05D31c914a87C6611C10748AEb04B58e8F, bytes32("USD"));
        }
        if (chainId == 4663) {
            currencies = new address[](6);
            ids = new bytes32[](6);
            (currencies[0], ids[0]) = (address(0), bytes32("ETH"));
            (currencies[1], ids[1]) = (0x0Bd7D308f8E1639FAb988df18A8011f41EAcAD73, bytes32("ETH"));
            (currencies[2], ids[2]) = (0x40858070814a57FdF33a613ae84fE0a8b4a874f7, bytes32("USD"));
            (currencies[3], ids[3]) = (0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34, bytes32("USD"));
            (currencies[4], ids[4]) = (0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168, bytes32("USD"));
            (currencies[5], ids[5]) = (0x4f11d7603D1B0D0f021Db552D8A6d88d7fa38ecf, bytes32("USD"));
        }
        if (chainId == 5042) {
            currencies = new address[](3);
            ids = new bytes32[](3);
            (currencies[0], ids[0]) = (address(0), bytes32("USD"));
            (currencies[1], ids[1]) = (0x0dC6b79F3c3854E4d74514fD4d29BE6c96Beee39, bytes32("USD"));
            (currencies[2], ids[2]) = (0x3600000000000000000000000000000000000000, bytes32("USD"));
        }
    }

    function _checkUnassignedAggregators(DestChain memory c) internal view {
        address[] memory hooks = _unassignedAggregatorHooks(c.chainId);
        for (uint256 i; i < hooks.length; i++) {
            L2PoolKey memory key = L2PoolKey(address(1), address(0xBEEF), 0x800000, 1, hooks[i]);
            assertEq(IL2V4FeePolicy(NEW_POLICY).rulesets(hooks[i]), address(0), "sampled hook is assigned");
            assertEq(
                IL2AggregatorHook(hooks[i]).protocolFeeFlags(), 2048, "sampled hook does not report the aggregator flag"
            );
            uint24 currentFee = IL2LegacyV4FeePolicy(c.oldPolicy).computeFee(key);
            uint24 newFee = IL2V4FeePolicy(NEW_POLICY).computeFee(key);
            assertGt(currentFee, 0, "current policy already gives 0");
            assertEq(newFee, 0, "new policy charges the unassigned hook");
            console2.log(
                string.concat(
                    "  unassigned aggregator hook ",
                    vm.toString(hooks[i]),
                    " current policy ",
                    _feeString(currentFee),
                    " -> new policy ",
                    _feeString(newFee)
                )
            );
        }
    }

    /// @dev Active hooks that report the aggregator flag but are not assigned in the new policy (sampled from recent
    /// HookSwap events). The current policy classifies them by that flag; the new policy does not.
    function _unassignedAggregatorHooks(uint256 chainId) internal pure returns (address[] memory hooks) {
        if (chainId == 42_161) {
            hooks = new address[](3);
            hooks[0] = 0xe20D347e51726e4590E3Bd5bb52de890987A2888;
            hooks[1] = 0xb28507FF46D1Db4C169F61ECdD36B807f3312888;
            hooks[2] = 0x9945AaE0Ea320E92834eA334714a27C896022888;
        }
        if (chainId == 10) {
            hooks = new address[](3);
            hooks[0] = 0xB0EfF297e263253e2682C0810817E59d37692888;
            hooks[1] = 0x9BC07600831346Bb158B9960FFeE51b67Da22888;
            hooks[2] = 0x61eB9439E508ebbE24CE3519156d0c69F60Aa888;
        }
        if (chainId == 56) {
            hooks = new address[](3);
            hooks[0] = 0x97247e476EAF095639d9eD5e5980271bB73d2888;
            hooks[1] = 0x8CfD07B68Eb53c0d065751447E6309b6f14B2888;
            hooks[2] = 0xDE55F963B80B04ED41A195b6543D072285F32888;
        }
        if (chainId == 137) {
            hooks = new address[](3);
            hooks[0] = 0x518c1708e757Aecb2c234fF3eB04708EfC522888;
            hooks[1] = 0x542C414b85B0d9dcfA7cA908Cd916E75Cb35E888;
            hooks[2] = 0x45F561707F6b052eaB9904B3860b6525B4eCa888;
        }
        if (chainId == 5042) {
            hooks = new address[](1);
            hooks[0] = 0x729266793739055E5892E8c69eC47Fff0a892888;
        }
    }

    function _pools(uint256 chainId) internal pure returns (L2PoolKey[] memory keys, uint8[] memory kinds) {
        if (chainId == 42_161) {
            keys = new L2PoolKey[](11);
            kinds = new uint8[](11);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0xaf88d065e77c8cC2239327C5EDb3A432268e5831, 500, 10, address(0)), 0);
            (keys[1], kinds[1]) =
            (L2PoolKey(address(0), 0xaf88d065e77c8cC2239327C5EDb3A432268e5831, 3000, 60, address(0)), 0);
            (keys[2], kinds[2]) =
            (
                L2PoolKey(
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9,
                    100,
                    1,
                    address(0)
                ),
                0
            );
            (keys[3], kinds[3]) =
            (L2PoolKey(address(0), 0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f, 3000, 60, address(0)), 0);
            (keys[4], kinds[4]) =
            (
                L2PoolKey(
                    0x82aF49447D8a07e3bd95BD0d56f35241523fBab1,
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    0,
                    1,
                    0x772d41Ff3325b5457be90cD79f0dD5C56Be12888
                ),
                1
            );
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9,
                    0,
                    1,
                    0x772d41Ff3325b5457be90cD79f0dD5C56Be12888
                ),
                1
            );
            (keys[6], kinds[6]) =
            (
                L2PoolKey(
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9,
                    8_388_608,
                    1,
                    0x08F1F30bC37ce96Ef8370d0cc7f550e3cAfc2888
                ),
                1
            );
            (keys[7], kinds[7]) =
            (
                L2PoolKey(
                    0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f,
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    8_388_608,
                    1,
                    0x08F1F30bC37ce96Ef8370d0cc7f550e3cAfc2888
                ),
                1
            );
            (keys[8], kinds[8]) =
            (
                L2PoolKey(
                    0x912CE59144191C1204E64559FE8253a0e49E6548,
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    8_388_608,
                    1,
                    0x3336B2BfC1Fc2edd5d0c34ABeAaFab379C742888
                ),
                1
            );
            (keys[9], kinds[9]) =
            (
                L2PoolKey(
                    0x004B506865409877C9fA29bfb1ebA929984B9bbC,
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    8_388_608,
                    1,
                    0x630e9CaC0ffF557Bd3A01DAa111ed253c771Bcc0
                ),
                2
            );
            (keys[10], kinds[10]) =
            (
                L2PoolKey(
                    0x004B506865409877C9fA29bfb1ebA929984B9bbC,
                    0xaf88d065e77c8cC2239327C5EDb3A432268e5831,
                    8_388_608,
                    2,
                    0x630e9CaC0ffF557Bd3A01DAa111ed253c771Bcc0
                ),
                2
            );
        }
        if (chainId == 8453) {
            keys = new L2PoolKey[](8);
            kinds = new uint8[](8);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913, 500, 10, address(0)), 0);
            (keys[1], kinds[1]) =
            (L2PoolKey(address(0), 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913, 3000, 60, address(0)), 0);
            (keys[2], kinds[2]) =
            (L2PoolKey(address(0), 0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf, 500, 10, address(0)), 0);
            (keys[3], kinds[3]) =
            (L2PoolKey(address(0), 0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf, 3000, 60, address(0)), 0);
            (keys[4], kinds[4]) =
            (
                L2PoolKey(
                    0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42,
                    0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913,
                    8_388_608,
                    1,
                    0xa17Be220BFb2325482b32E5C6e3d7cF2b7702888
                ),
                1
            );
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42,
                    0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913,
                    8_388_608,
                    50,
                    0xa17Be220BFb2325482b32E5C6e3d7cF2b7702888
                ),
                1
            );
            (keys[6], kinds[6]) =
            (
                L2PoolKey(
                    0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42,
                    0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913,
                    8_388_608,
                    1,
                    0xa1d866042c0989570Cc35ce102C03d14184EE888
                ),
                1
            );
            (keys[7], kinds[7]) =
            (
                L2PoolKey(
                    0x60a3E35Cc302bFA44Cb288Bc5a4F316Fdb1adb42,
                    0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913,
                    8_388_608,
                    50,
                    0xa1d866042c0989570Cc35ce102C03d14184EE888
                ),
                1
            );
        }
        if (chainId == 10) {
            keys = new L2PoolKey[](6);
            kinds = new uint8[](6);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85, 500, 10, address(0)), 0);
            (keys[1], kinds[1]) =
            (L2PoolKey(address(0), 0x4200000000000000000000000000000000000042, 3000, 60, address(0)), 0);
            (keys[2], kinds[2]) =
            (
                L2PoolKey(
                    0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85,
                    0x4200000000000000000000000000000000000042,
                    3000,
                    60,
                    address(0)
                ),
                0
            );
            (keys[3], kinds[3]) =
            (L2PoolKey(address(0), 0x94b008aA00579c1307B0EF2c499aD98a8ce58e58, 500, 10, address(0)), 0);
            (keys[4], kinds[4]) =
            (
                L2PoolKey(
                    0x4200000000000000000000000000000000000006,
                    0x4200000000000000000000000000000000000042,
                    8_388_608,
                    100,
                    0x05890f258EAd5Ed8de9F9d5C6CDd2e9ddDAf2888
                ),
                1
            );
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85,
                    0x94b008aA00579c1307B0EF2c499aD98a8ce58e58,
                    0,
                    1,
                    0x77181D2d7B3b116Bb4bdF8c897416A28b9412888
                ),
                1
            );
        }
        if (chainId == 56) {
            keys = new L2PoolKey[](9);
            kinds = new uint8[](9);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0x55d398326f99059fF775485246999027B3197955, 500, 10, address(0)), 0);
            (keys[1], kinds[1]) =
            (L2PoolKey(address(0), 0x55d398326f99059fF775485246999027B3197955, 3000, 60, address(0)), 0);
            (keys[2], kinds[2]) =
            (
                L2PoolKey(
                    0x55d398326f99059fF775485246999027B3197955,
                    0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d,
                    100,
                    1,
                    address(0)
                ),
                0
            );
            (keys[3], kinds[3]) =
            (
                L2PoolKey(
                    0x55d398326f99059fF775485246999027B3197955,
                    0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d,
                    1,
                    1,
                    address(0)
                ),
                0
            );
            (keys[4], kinds[4]) =
            (L2PoolKey(address(0), 0x7130d2A12B9BCbFAe4f2634d864A1Ee1Ce3Ead9c, 500, 10, address(0)), 0);
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0x9b8E987e6fEc8Cf1380C4dcA7071e2C7853AEEA1,
                    0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c,
                    2500,
                    50,
                    0x41691981ca3a53EE3e714f2a316CDAB831C12888
                ),
                1
            );
            (keys[6], kinds[6]) =
            (
                L2PoolKey(
                    0x55d398326f99059fF775485246999027B3197955,
                    0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c,
                    8_388_608,
                    1,
                    0x777FC99B67EecBAB36F98aAEF5A2052dAFDc2888
                ),
                1
            );
            (keys[7], kinds[7]) =
            (
                L2PoolKey(
                    0x2c3a8Ee94dDD97244a93Bc48298f97d2C412F7Db,
                    0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c,
                    100,
                    1,
                    0x4a64b02981C8752B22C67a507c17bBe463022888
                ),
                1
            );
            (keys[8], kinds[8]) =
            (
                L2PoolKey(
                    0x7C8217517ed4711fe2DECCdFefFE8d906b9Ae11F,
                    0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c,
                    100,
                    1,
                    0xB807c6B295A8d548F49419A75292218F4E8A2888
                ),
                1
            );
        }
        if (chainId == 137) {
            keys = new L2PoolKey[](8);
            kinds = new uint8[](8);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0x3c499c542cEF5E3811e1192ce70d8cC03d5c3359, 3000, 60, address(0)), 0);
            (keys[1], kinds[1]) =
            (L2PoolKey(address(0), 0x7ceB23fD6bC0adD59E62ac25578270cFf1b9f619, 3000, 60, address(0)), 0);
            (keys[2], kinds[2]) =
            (
                L2PoolKey(
                    0x3c499c542cEF5E3811e1192ce70d8cC03d5c3359,
                    0xc2132D05D31c914a87C6611C10748AEb04B58e8F,
                    100,
                    1,
                    address(0)
                ),
                0
            );
            (keys[3], kinds[3]) =
            (L2PoolKey(address(0), 0xc2132D05D31c914a87C6611C10748AEb04B58e8F, 500, 10, address(0)), 0);
            (keys[4], kinds[4]) =
            (
                L2PoolKey(
                    0x3c499c542cEF5E3811e1192ce70d8cC03d5c3359,
                    0x7ceB23fD6bC0adD59E62ac25578270cFf1b9f619,
                    8_388_608,
                    1,
                    0xF6E170d6ea82C005E90c101e65A57784Be072888
                ),
                1
            );
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174,
                    0x7ceB23fD6bC0adD59E62ac25578270cFf1b9f619,
                    0,
                    2,
                    0xa2f810C4cA8ADAdAe2d383DdCb6c95a8D1fA2888
                ),
                1
            );
            (keys[6], kinds[6]) =
            (
                L2PoolKey(
                    0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174,
                    0x7ceB23fD6bC0adD59E62ac25578270cFf1b9f619,
                    8_388_608,
                    1,
                    0xF6E170d6ea82C005E90c101e65A57784Be072888
                ),
                1
            );
            (keys[7], kinds[7]) =
            (
                L2PoolKey(
                    0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174,
                    0x7ceB23fD6bC0adD59E62ac25578270cFf1b9f619,
                    8_388_608,
                    1,
                    0xBaB3aE70F7dE795d3f658Bd5Cc226Bab3B5F2888
                ),
                1
            );
        }
        if (chainId == 4663) {
            keys = new L2PoolKey[](12);
            kinds = new uint8[](12);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168, 100, 1, address(0)), 0);
            (keys[1], kinds[1]) =
            (L2PoolKey(address(0), 0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168, 500, 10, address(0)), 0);
            (keys[2], kinds[2]) =
            (L2PoolKey(address(0), 0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168, 3000, 60, address(0)), 0);
            (keys[3], kinds[3]) =
            (L2PoolKey(address(0), 0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168, 1, 1, address(0)), 0);
            (keys[4], kinds[4]) =
            (
                L2PoolKey(
                    0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168,
                    0x80E10255A83B257F5A8674D363F547842aa53b8e,
                    8_388_608,
                    10,
                    0xA1AD09c98710d2C709e3bea03708823255312888
                ),
                1
            );
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0x39dBED3a2bd333467115dE45665cC57F813C4571,
                    0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168,
                    8_388_608,
                    60,
                    0xA1AD09c98710d2C709e3bea03708823255312888
                ),
                1
            );
            (keys[6], kinds[6]) =
            (
                L2PoolKey(
                    0x5e81213613b6B86EaB4c6c50d718d34359459786,
                    0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168,
                    8_388_608,
                    200,
                    0xA117C4f25474b1283345E4DF8D88b9aeC4F62888
                ),
                1
            );
            (keys[7], kinds[7]) =
            (
                L2PoolKey(
                    0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168,
                    0xAa07A0e9209e16aC99708C3EC70159c6eF3128A3,
                    8_388_608,
                    100,
                    0xA117C4f25474b1283345E4DF8D88b9aeC4F62888
                ),
                1
            );
            (keys[8], kinds[8]) =
            (
                L2PoolKey(
                    0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC,
                    0xf1b95AE4E7700b962714702EA53784Dc8492a856,
                    8_388_608,
                    1,
                    0xd061f665d1c4816787FCeAa168FA66c59d3Abcc0
                ),
                2
            );
            (keys[9], kinds[9]) =
            (
                L2PoolKey(
                    0x4a0E65A3EcceC6dBe60AE065F2e7bb85Fae35eEa,
                    0x9B8294F24453379aa87C807ab82bf1d5722153Fc,
                    8_388_608,
                    1,
                    0xd061f665d1c4816787FCeAa168FA66c59d3Abcc0
                ),
                2
            );
            (keys[10], kinds[10]) =
            (
                L2PoolKey(
                    0x117cc2133c37B721F49dE2A7a74833232B3B4C0C,
                    0x533C5571ae586985E1FDDFAa24304284d970C62a,
                    8_388_608,
                    1,
                    0xd061f665d1c4816787FCeAa168FA66c59d3Abcc0
                ),
                2
            );
            (keys[11], kinds[11]) =
            (
                L2PoolKey(
                    address(0),
                    0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168,
                    8_388_608,
                    1,
                    0x987E330F00B79864a07FE81dFaC344D0078ABCC0
                ),
                3
            );
        }
        if (chainId == 5042) {
            keys = new L2PoolKey[](6);
            kinds = new uint8[](6);
            (keys[0], kinds[0]) =
            (L2PoolKey(address(0), 0x3600000000000000000000000000000000000000, 100, 1, address(0)), 0);
            (keys[1], kinds[1]) =
            (
                L2PoolKey(
                    0x3600000000000000000000000000000000000000,
                    0xbEf5f6d51CB62b58e6A8f77868681825C6fe21c1,
                    500,
                    10,
                    address(0)
                ),
                0
            );
            (keys[2], kinds[2]) =
            (L2PoolKey(address(0), 0xe2b9EeA997bfce7B0ec749875A7Aa2086db17777, 2500, 50, address(0)), 0);
            (keys[3], kinds[3]) =
            (L2PoolKey(address(0), 0x0B97FDC2CE016D41fD6927cE1c46604306ce7777, 2500, 50, address(0)), 0);
            (keys[4], kinds[4]) =
            (
                L2PoolKey(
                    0x3600000000000000000000000000000000000000,
                    0xbEf5f6d51CB62b58e6A8f77868681825C6fe21c1,
                    8_388_608,
                    1,
                    0x0bF6BD200bB39dF2D85578D1725e3F40d6682888
                ),
                1
            );
            (keys[5], kinds[5]) =
            (
                L2PoolKey(
                    0x128cC466B61f542da60c70e3aA11c10e19B84EDB,
                    0x3600000000000000000000000000000000000000,
                    8_388_608,
                    50,
                    0x0bF6BD200bB39dF2D85578D1725e3F40d6682888
                ),
                1
            );
        }
    }
}
