// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Vm } from "@forge-std/src/Vm.sol";
import { UNI_Governance } from "@uniswap/uniswap.t.sol";
import { IGovernor } from "@uniswap/interfaces/IGovernor.sol";
import { IArbitrumInbox } from "@uniswap/interfaces/IArbitrumInbox.sol";
import {
    ICrossChainAccount,
    ICrossDomainMessenger,
    IFxRoot,
    IUniswapWormholeMessageSender
} from "@uniswap/interfaces/ICrossChainGovernance.sol";
import { IPoolManager } from "@uniswap/interfaces/IPoolManager.sol";
import { IV4FeeAdapter, PoolKey } from "@uniswap/interfaces/IV4FeeAdapter.sol";
import { IV4AggregatorHookRuleset, IV4FeePolicy, IV4StaticCurveRuleset } from "@uniswap/interfaces/IV4FeePolicy.sol";

interface IL1BridgeViews {
    function owner() external view returns (address);
    function bridge() external view returns (address);
    function rollup() external view returns (address);
    function chainId() external view returns (uint256);
    function systemConfig() external view returns (address);
    function l2ChainId() external view returns (uint256);
    function fxChild() external view returns (address);
    function stateSender() external view returns (address);
    function nextSequence(address emitter) external view returns (uint64);
    function calculateRetryableSubmissionFee(uint256 dataLength, uint256 baseFee) external view returns (uint256);
}

interface IAggregatorHookFees {
    function protocolFeeMultiplier() external view returns (uint24);
}

interface IStablePairHookConfig {
    function feeConfig(bytes32 poolId) external view returns (uint24, uint24, uint8, uint160);
}

interface IVolatilePairHookConfig {
    function feeConfig(bytes32 poolId)
        external
        view
        returns (uint24, uint24, uint24, uint24, uint24, uint24, uint24, uint24, uint24, uint24);
}

contract Proposal_UNI_104_Upgrade_V4_Fee_System_Test is UNI_Governance {
    uint256 constant expectedProposalId = 104;

    IPoolManager public constant ETHEREUM_POOL_MANAGER = IPoolManager(0x000000000004444c5dc75cB358380D2e3dE08A90);
    IV4FeeAdapter public constant ETHEREUM_V4_FEE_ADAPTER = IV4FeeAdapter(0x89A5D5bF00a27D55c02951E49078a5C5771051dB);
    IV4FeePolicy public constant ETHEREUM_NEW_V4_FEE_POLICY = IV4FeePolicy(0xbCe71080bAf207918941f8fE1a50CB43A1F00AcB);
    address public constant ETHEREUM_CURRENT_V4_FEE_POLICY = 0x1cd822b70a0591420F65E94b9B3A0D0b0fB3a314;
    address public constant ETHEREUM_HOOKLESS_RULESET = 0x6d01c9682925CfffC483872F27135Bfcec839f68;
    address public constant ETHEREUM_AGGREGATOR_RULESET = 0xeaa9e5a405F65C49A19bE5C2B02A3Eb2a0E63A13;
    address public constant AGGREGATOR_RULESET_KEY = address(uint160(uint256(keccak256("AGGREGATOR"))));
    address public constant HOOKED_STATIC_FEE_KEY = address(1);
    uint24 public constant AGGREGATOR_VOLATILE_PIPS = 1000;
    uint24 public constant AGGREGATOR_STABLE_PIPS = 300;
    address public constant L2_NEW_V4_FEE_POLICY = 0xEDC9e34066CbeA0CE9876f7E96E341aB6565Be91;

    IArbitrumInbox public constant ARBITRUM_INBOX = IArbitrumInbox(0x4Dbd4fc535Ac27206064B68FfCf827b0A60BAB3f);
    address public constant ARBITRUM_BRIDGE = 0x8315177aB297bA92A06054cE80a67Ed4DBd7ed3a;
    address public constant ARBITRUM_POOL_MANAGER = 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32;
    address public constant ARBITRUM_V4_FEE_ADAPTER = 0x6b3C04567CC62fc5D6AB8D50f1bc1Dee161eb2Cc;

    ICrossDomainMessenger public constant BASE_MESSENGER =
        ICrossDomainMessenger(0x866E82a600A1414e583f7F13623F1aC5d58b0Afa);
    address public constant BASE_CROSS_CHAIN_ACCOUNT = 0x31FAfd4889FA1269F7a13A66eE0fB458f27D72A9;
    address public constant BASE_POOL_MANAGER = 0x498581fF718922c3f8e6A244956aF099B2652b2b;
    address public constant BASE_V4_FEE_ADAPTER = 0xc53DD825dedBE7814562528A1A30e8e5BCbB4b55;

    ICrossDomainMessenger public constant OPTIMISM_MESSENGER =
        ICrossDomainMessenger(0x25ace71c97B33Cc4729CF772ae268934F7ab5fA1);
    address public constant OPTIMISM_CROSS_CHAIN_ACCOUNT = 0xa1dD330d602c32622AA270Ea73d078B803Cb3518;
    address public constant OPTIMISM_POOL_MANAGER = 0x9a13F98Cb987694C9F086b1F5eB990EeA8264Ec3;
    address public constant OPTIMISM_V4_FEE_ADAPTER = 0xd85393784234fB2ee4f077867A8B78E1aD4cE56B;

    IUniswapWormholeMessageSender public constant WORMHOLE_SENDER =
        IUniswapWormholeMessageSender(0xf5F4496219F31CDCBa6130B5402873624585615a);
    address public constant WORMHOLE_CORE = 0x98f3c9e6E3fAce36bAAd05FE09d375Ef1464288B;
    uint16 public constant ETHEREUM_WORMHOLE_CHAIN_ID = 2;
    uint8 public constant WORMHOLE_CONSISTENCY_LEVEL = 1;
    bytes32 public constant WORMHOLE_PAYLOAD_VERSION = keccak256(
        abi.encode(
            "UniswapWormholeMessageSenderV1 (bytes32 receivedMessagePayloadVersion, address[] memory targets, uint256[] memory values, bytes[] memory datas, address messageReceiver, uint16 receiverChainId)"
        )
    );
    address public constant BNB_WORMHOLE_RECEIVER = 0x341c1511141022cf8eE20824Ae0fFA3491F1302b;
    uint16 public constant BNB_WORMHOLE_CHAIN_ID = 4;
    address public constant BNB_POOL_MANAGER = 0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF;
    address public constant BNB_V4_FEE_ADAPTER = 0x66276D2e80784180E4B9b859e4327b9C5646B87c;

    IFxRoot public constant POLYGON_FX_ROOT = IFxRoot(0xfe5e5D361b2ad62c541bAb87C45a0B9B018389a2);
    address public constant POLYGON_STATE_SENDER = 0x28e4F3a7f651294B9564800b2D01f35189A5bFbE;
    address public constant POLYGON_FX_CHILD = 0x8397259c983751DAf40400790063935a11afa28a;
    address public constant POLYGON_ETHEREUM_PROXY = 0x8a1B966aC46F42275860f905dbC75EfBfDC12374;
    address public constant POLYGON_POOL_MANAGER = 0x67366782805870060151383F4BbFF9daB53e5cD6;
    address public constant POLYGON_V4_FEE_ADAPTER = 0x59e84309Afa65F084F9c03668583d231afB12cc6;

    IArbitrumInbox public constant ROBINHOOD_INBOX = IArbitrumInbox(0x1A07cc4BD17E0118BdB54D70990D2158AbAD7a2D);
    address public constant ROBINHOOD_BRIDGE = 0xDf8755334ce7A73cCF6b581C02eA649AE3E864b3;
    address public constant ROBINHOOD_POOL_MANAGER = 0x8366a39CC670B4001A1121B8F6A443A643e40951;
    address public constant ROBINHOOD_V4_FEE_ADAPTER = 0x6d0009504D129CF5002Dba61D9Ae8575AA79314c;

    address public constant ARC_WORMHOLE_RECEIVER = 0xbCA30b5429935205037069cF5b8A165F55d05a75;
    uint16 public constant ARC_WORMHOLE_CHAIN_ID = 71;
    address public constant ARC_POOL_MANAGER = 0x8366a39CC670B4001A1121B8F6A443A643e40951;
    address public constant ARC_V4_FEE_ADAPTER = 0x2f2bd3F43880b9644211f16d861b0672aaB23782;

    address public constant ALIASED_TIMELOCK = 0x2BAD8182C09F50c8318d769245beA52C32Be46CD;
    uint256 public constant MAX_SUBMISSION_COST = 10_000_000_000_000_000;
    uint256 public constant RETRYABLE_GAS_LIMIT = 200_000;
    uint256 public constant MAX_FEE_PER_GAS = 100_000_000;
    uint256 public constant RETRYABLE_TICKET_VALUE = MAX_SUBMISSION_COST + RETRYABLE_GAS_LIMIT * MAX_FEE_PER_GAS;
    uint8 public constant RETRYABLE_MESSAGE_KIND = 9;
    uint32 public constant OP_MIN_GAS_LIMIT = 200_000;

    uint256 public constant ARBITRUM_CHAIN_ID = 42_161;
    uint256 public constant ROBINHOOD_CHAIN_ID = 4663;
    uint256 public constant BASE_CHAIN_ID = 8453;
    uint256 public constant OPTIMISM_CHAIN_ID = 10;

    uint24 internal constant DYNAMIC_FEE = 0x800000;
    uint8 internal constant UNCHANGED_CURVE = 0;
    uint8 internal constant NEW_CURVE = 1;
    uint8 internal constant STABLE_PAIR = 2;
    uint8 internal constant VOLATILE_PAIR = 3;
    uint8 internal constant AGGREGATOR_VOLATILE = 4;
    uint8 internal constant AGGREGATOR_STABLE = 5;
    uint8 internal constant NO_FEE = 6;
    address internal constant FEE_PUSHER = address(0xFEE5);

    bytes32 internal constant BRIDGE_MESSAGE_DELIVERED =
        keccak256("MessageDelivered(uint256,bytes32,address,uint8,address,bytes32,uint256,uint64)");
    bytes32 internal constant LOG_MESSAGE_PUBLISHED =
        keccak256("LogMessagePublished(address,uint64,uint32,bytes,uint8)");
    bytes32 internal constant STATE_SYNCED = keccak256("StateSynced(uint256,address,bytes)");

    address private previousPolicy;
    uint256 private governorBalanceBefore;
    uint256 private timelockBalanceBefore;
    uint256 private arbitrumBridgeBalanceBefore;
    uint256 private robinhoodBridgeBalanceBefore;
    uint64 private wormholeSequenceBefore;
    uint24[] private sampleFeesBefore;

    function _selectFork() public override {
        vm.createSelectFork({ blockNumber: 26_601_645, urlOrAlias: "mainnet" });
    }

    function _proposer() public pure override returns (address) {
        return 0x9b80faC997Ac08e82d71E3aF23a9F1A369FD03c0;
    }

    function _beforeProposal() public override {
        uint256 setPolicyGas = _measureSetPolicyGas();
        // The Arbitrum, Base, OP, BNB, Polygon and Robinhood adapters run the Ethereum adapter bytecode.
        assertLt(setPolicyGas, RETRYABLE_GAS_LIMIT, "Retryable gas limit must cover setPolicy");
        assertLt(setPolicyGas, OP_MIN_GAS_LIMIT, "OP Stack gas limit must cover setPolicy");

        (, address onchainProposer,,,,,,,,) = governor.proposals(expectedProposalId);
        assertEq(onchainProposer, proposer, "Proposer mismatch");
        _assertActionsMatchChain();
        // Executed proposals 100 and 102 installed the same adapters as fee controllers through the same routes.
        _assertRoutesOfExecutedProposals();
        _assertBridgesServeTheirChains();

        previousPolicy = address(ETHEREUM_V4_FEE_ADAPTER.policy());
        assertEq(previousPolicy, ETHEREUM_CURRENT_V4_FEE_POLICY, "Unexpected current Ethereum policy");
        assertEq(
            ETHEREUM_POOL_MANAGER.protocolFeeController(),
            address(ETHEREUM_V4_FEE_ADAPTER),
            "Adapter must be the Ethereum protocol fee controller"
        );
        assertEq(ETHEREUM_V4_FEE_ADAPTER.owner(), address(timelock), "Timelock must own the Ethereum adapter");
        assertEq(ETHEREUM_NEW_V4_FEE_POLICY.owner(), address(timelock), "Timelock must own the new policy");
        assertEq(ETHEREUM_NEW_V4_FEE_POLICY.feeSetter(), address(timelock), "Timelock must set the new policy fees");
        assertEq(ETHEREUM_NEW_V4_FEE_POLICY.defaultFee(), 0, "Global default fee must be 0");
        assertEq(
            ETHEREUM_NEW_V4_FEE_POLICY.rulesets(address(0)), ETHEREUM_HOOKLESS_RULESET, "Hookless ruleset mismatch"
        );
        _assertEthereumConfiguration();

        assertEq(IL1BridgeViews(address(WORMHOLE_SENDER)).owner(), address(timelock), "Timelock must own the sender");
        assertEq(ALIASED_TIMELOCK.code.length, 0, "Refund address must not be aliased again by the Inbox");
        assertGt(block.basefee, 0, "Fork basefee must be set");
        uint256 l2CallLength = _setPolicyCalldata(L2_NEW_V4_FEE_POLICY).length;
        assertGe(
            MAX_SUBMISSION_COST,
            IL1BridgeViews(address(ARBITRUM_INBOX)).calculateRetryableSubmissionFee(l2CallLength, block.basefee),
            "Arbitrum submission cost too low"
        );
        assertGe(
            MAX_SUBMISSION_COST,
            IL1BridgeViews(address(ROBINHOOD_INBOX)).calculateRetryableSubmissionFee(l2CallLength, block.basefee),
            "Robinhood submission cost too low"
        );

        wormholeSequenceBefore = IL1BridgeViews(WORMHOLE_CORE).nextSequence(address(WORMHOLE_SENDER));
        _recordSampleFees();
        governorBalanceBefore = address(governor).balance;
        timelockBalanceBefore = address(timelock).balance;
        arbitrumBridgeBalanceBefore = ARBITRUM_BRIDGE.balance;
        robinhoodBridgeBalanceBefore = ROBINHOOD_BRIDGE.balance;
        // The executor attaches the retryable ETH to execute(); the harness funds the Governor instead.
        vm.deal(address(governor), governorBalanceBefore + 2 * RETRYABLE_TICKET_VALUE);
        vm.recordLogs();
    }

    function _generateCallData()
        public
        override
        returns (address[] memory, uint256[] memory, string[] memory, bytes[] memory, string memory)
    {
        targets = new address[](8);
        values = new uint256[](8);
        calldatas = new bytes[](8);
        signatures = new string[](8);

        targets[0] = address(ETHEREUM_V4_FEE_ADAPTER);
        calldatas[0] = _setPolicyCalldata(address(ETHEREUM_NEW_V4_FEE_POLICY));

        targets[1] = address(ARBITRUM_INBOX);
        values[1] = RETRYABLE_TICKET_VALUE;
        calldatas[1] = _retryableTicketCalldata(ARBITRUM_V4_FEE_ADAPTER);

        targets[2] = address(BASE_MESSENGER);
        calldatas[2] = _opStackMessageCalldata(BASE_CROSS_CHAIN_ACCOUNT, BASE_V4_FEE_ADAPTER);

        targets[3] = address(OPTIMISM_MESSENGER);
        calldatas[3] = _opStackMessageCalldata(OPTIMISM_CROSS_CHAIN_ACCOUNT, OPTIMISM_V4_FEE_ADAPTER);

        targets[4] = address(WORMHOLE_SENDER);
        calldatas[4] = _wormholeMessageCalldata(BNB_V4_FEE_ADAPTER, BNB_WORMHOLE_RECEIVER, BNB_WORMHOLE_CHAIN_ID);

        targets[5] = address(POLYGON_FX_ROOT);
        calldatas[5] = _polygonMessageCalldata();

        targets[6] = address(ROBINHOOD_INBOX);
        values[6] = RETRYABLE_TICKET_VALUE;
        calldatas[6] = _retryableTicketCalldata(ROBINHOOD_V4_FEE_ADAPTER);

        targets[7] = address(WORMHOLE_SENDER);
        calldatas[7] = _wormholeMessageCalldata(ARC_V4_FEE_ADAPTER, ARC_WORMHOLE_RECEIVER, ARC_WORMHOLE_CHAIN_ID);

        proposalId = expectedProposalId;
        description = getDescriptionFromMarkdown();

        return (targets, values, signatures, calldatas, description);
    }

    function _afterExecution() public override {
        assertEq(
            address(ETHEREUM_V4_FEE_ADAPTER.policy()),
            address(ETHEREUM_NEW_V4_FEE_POLICY),
            "Ethereum adapter must use the new policy"
        );
        assertNotEq(address(ETHEREUM_V4_FEE_ADAPTER.policy()), previousPolicy, "Ethereum policy must change");
        assertEq(ETHEREUM_V4_FEE_ADAPTER.owner(), address(timelock), "Timelock must still own the adapter");
        assertEq(ETHEREUM_NEW_V4_FEE_POLICY.owner(), address(timelock), "Timelock must still own the new policy");

        assertEq(address(governor).balance, governorBalanceBefore, "Governor must spend exactly two retryable tickets");
        assertEq(address(timelock).balance, timelockBalanceBefore, "Timelock must not keep retryable ETH");
        assertEq(
            ARBITRUM_BRIDGE.balance,
            arbitrumBridgeBalanceBefore + RETRYABLE_TICKET_VALUE,
            "Arbitrum bridge must receive one ticket value"
        );
        assertEq(
            ROBINHOOD_BRIDGE.balance,
            robinhoodBridgeBalanceBefore + RETRYABLE_TICKET_VALUE,
            "Robinhood bridge must receive one ticket value"
        );

        Vm.Log[] memory logs = vm.getRecordedLogs();
        Vm.Log memory updated = _onlyLog(logs, address(ETHEREUM_V4_FEE_ADAPTER), IV4FeeAdapter.PolicyUpdated.selector);
        assertEq(updated.topics[1], _topic(previousPolicy), "PolicyUpdated old policy");
        assertEq(updated.topics[2], _topic(address(ETHEREUM_NEW_V4_FEE_POLICY)), "PolicyUpdated new policy");

        _assertRetryableLogs(logs, ARBITRUM_INBOX, ARBITRUM_BRIDGE, ARBITRUM_V4_FEE_ADAPTER);
        _assertRetryableLogs(logs, ROBINHOOD_INBOX, ROBINHOOD_BRIDGE, ROBINHOOD_V4_FEE_ADAPTER);
        _assertOpStackLog(logs, BASE_MESSENGER, BASE_CROSS_CHAIN_ACCOUNT, BASE_V4_FEE_ADAPTER);
        _assertOpStackLog(logs, OPTIMISM_MESSENGER, OPTIMISM_CROSS_CHAIN_ACCOUNT, OPTIMISM_V4_FEE_ADAPTER);
        _assertWormholeLogs(logs);
        _assertPolygonLog(logs);
        _assertSampleFeePushes();
    }

    function _setPolicyCalldata(address policy) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IV4FeeAdapter.setPolicy.selector, policy);
    }

    function _retryableTicketCalldata(address adapter) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            IArbitrumInbox.createRetryableTicket.selector,
            adapter,
            0,
            MAX_SUBMISSION_COST,
            ALIASED_TIMELOCK,
            ALIASED_TIMELOCK,
            RETRYABLE_GAS_LIMIT,
            MAX_FEE_PER_GAS,
            _setPolicyCalldata(L2_NEW_V4_FEE_POLICY)
        );
    }

    function _forwardCalldata(address adapter) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ICrossChainAccount.forward.selector, adapter, _setPolicyCalldata(L2_NEW_V4_FEE_POLICY)
        );
    }

    function _opStackMessageCalldata(address crossChainAccount, address adapter) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ICrossDomainMessenger.sendMessage.selector, crossChainAccount, _forwardCalldata(adapter), OP_MIN_GAS_LIMIT
        );
    }

    function _remoteSetPolicy(address adapter)
        internal
        pure
        returns (address[] memory remoteTargets, uint256[] memory remoteValues, bytes[] memory remoteCalldatas)
    {
        remoteTargets = new address[](1);
        remoteValues = new uint256[](1);
        remoteCalldatas = new bytes[](1);
        remoteTargets[0] = adapter;
        remoteCalldatas[0] = _setPolicyCalldata(L2_NEW_V4_FEE_POLICY);
    }

    function _wormholeMessageCalldata(
        address adapter,
        address receiver,
        uint16 chainId
    )
        internal
        pure
        returns (bytes memory)
    {
        (address[] memory remoteTargets, uint256[] memory remoteValues, bytes[] memory remoteCalldatas) =
            _remoteSetPolicy(adapter);
        return abi.encodeWithSelector(
            IUniswapWormholeMessageSender.sendMessage.selector,
            remoteTargets,
            remoteValues,
            remoteCalldatas,
            receiver,
            chainId
        );
    }

    function _wormholePayload(address adapter, address receiver, uint16 chainId) internal pure returns (bytes memory) {
        (address[] memory remoteTargets, uint256[] memory remoteValues, bytes[] memory remoteCalldatas) =
            _remoteSetPolicy(adapter);
        return abi.encode(WORMHOLE_PAYLOAD_VERSION, remoteTargets, remoteValues, remoteCalldatas, receiver, chainId);
    }

    function _polygonPayload() internal pure returns (bytes memory) {
        (address[] memory remoteTargets, uint256[] memory remoteValues, bytes[] memory remoteCalldatas) =
            _remoteSetPolicy(POLYGON_V4_FEE_ADAPTER);
        // Polygon's EthereumProxy decodes (address[], bytes[], uint256[]) in this order.
        return abi.encode(remoteTargets, remoteCalldatas, remoteValues);
    }

    function _polygonMessageCalldata() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IFxRoot.sendMessageToChild.selector, POLYGON_ETHEREUM_PROXY, _polygonPayload());
    }

    function _measureSetPolicyGas() internal returns (uint256 gasUsed) {
        uint256 snapshot = vm.snapshotState();
        vm.prank(address(timelock));
        uint256 gasBefore = gasleft();
        ETHEREUM_V4_FEE_ADAPTER.setPolicy(ETHEREUM_NEW_V4_FEE_POLICY);
        gasUsed = gasBefore - gasleft();
        vm.revertToState(snapshot);
    }

    function _assertActionsMatchChain() internal view {
        (
            address[] memory onchainTargets,
            uint256[] memory onchainValues,
            string[] memory onchainSignatures,
            bytes[] memory onchainCalldatas
        ) = governor.getActions(expectedProposalId);
        assertEq(onchainTargets.length, targets.length, "On-chain action count mismatch");
        for (uint256 i = 0; i < onchainTargets.length; i++) {
            string memory index = vm.toString(i);
            assertEq(onchainTargets[i], targets[i], string.concat("On-chain target mismatch at index ", index));
            assertEq(onchainValues[i], values[i], string.concat("On-chain value mismatch at index ", index));
            assertEq(onchainSignatures[i], signatures[i], string.concat("On-chain signature mismatch at index ", index));
            assertEq(onchainCalldatas[i], calldatas[i], string.concat("On-chain calldata mismatch at index ", index));
        }

        _assertSetPolicy(onchainCalldatas[0], address(ETHEREUM_NEW_V4_FEE_POLICY));
        _assertRetryableTicket(onchainCalldatas[1], onchainValues[1], ARBITRUM_V4_FEE_ADAPTER);
        _assertOpStackMessage(onchainCalldatas[2], BASE_CROSS_CHAIN_ACCOUNT, BASE_V4_FEE_ADAPTER);
        _assertOpStackMessage(onchainCalldatas[3], OPTIMISM_CROSS_CHAIN_ACCOUNT, OPTIMISM_V4_FEE_ADAPTER);
        _assertWormholeMessage(onchainCalldatas[4], BNB_V4_FEE_ADAPTER, BNB_WORMHOLE_RECEIVER, BNB_WORMHOLE_CHAIN_ID);
        _assertPolygonMessage(onchainCalldatas[5]);
        _assertRetryableTicket(onchainCalldatas[6], onchainValues[6], ROBINHOOD_V4_FEE_ADAPTER);
        _assertWormholeMessage(onchainCalldatas[7], ARC_V4_FEE_ADAPTER, ARC_WORMHOLE_RECEIVER, ARC_WORMHOLE_CHAIN_ID);
    }

    function _assertRoutesOfExecutedProposals() internal view {
        (address[] memory actions100, bytes[] memory calls100) = _executedActions(100);
        (address[] memory actions102, bytes[] memory calls102) = _executedActions(102);
        address target;
        bytes memory data;

        assertEq(actions100[0], address(ETHEREUM_POOL_MANAGER), "Proposal 100 Ethereum target");
        _assertInstalled(actions100[0], calls100[0], address(ETHEREUM_POOL_MANAGER), address(ETHEREUM_V4_FEE_ADAPTER));
        assertEq(actions100[1], address(ARBITRUM_INBOX), "Proposal 100 Arbitrum route");
        (target, data) = _executedRetryableCall(calls100[1]);
        _assertInstalled(target, data, ARBITRUM_POOL_MANAGER, ARBITRUM_V4_FEE_ADAPTER);
        assertEq(actions100[2], address(BASE_MESSENGER), "Proposal 100 Base route");
        (target, data) = _executedForwardedCall(calls100[2], BASE_CROSS_CHAIN_ACCOUNT);
        _assertInstalled(target, data, BASE_POOL_MANAGER, BASE_V4_FEE_ADAPTER);
        assertEq(actions100[3], address(WORMHOLE_SENDER), "Proposal 100 BNB Chain route");
        (target, data) = _executedWormholeCall(calls100[3], 0, BNB_WORMHOLE_RECEIVER, BNB_WORMHOLE_CHAIN_ID);
        _assertInstalled(target, data, BNB_POOL_MANAGER, BNB_V4_FEE_ADAPTER);
        assertEq(actions100[4], address(POLYGON_FX_ROOT), "Proposal 100 Polygon route");
        (target, data) = _executedPolygonCall(calls100[4]);
        _assertInstalled(target, data, POLYGON_POOL_MANAGER, POLYGON_V4_FEE_ADAPTER);
        assertEq(actions100[5], address(OPTIMISM_MESSENGER), "Proposal 100 OP route");
        (target, data) = _executedForwardedCall(calls100[5], OPTIMISM_CROSS_CHAIN_ACCOUNT);
        _assertInstalled(target, data, OPTIMISM_POOL_MANAGER, OPTIMISM_V4_FEE_ADAPTER);
        assertEq(actions100[6], address(ROBINHOOD_INBOX), "Proposal 100 Robinhood route");
        (target, data) = _executedRetryableCall(calls100[6]);
        _assertInstalled(target, data, ROBINHOOD_POOL_MANAGER, ROBINHOOD_V4_FEE_ADAPTER);
        assertEq(actions102[2], address(WORMHOLE_SENDER), "Proposal 102 Arc route");
        (target, data) = _executedWormholeCall(calls102[2], 2, ARC_WORMHOLE_RECEIVER, ARC_WORMHOLE_CHAIN_ID);
        _assertInstalled(target, data, ARC_POOL_MANAGER, ARC_V4_FEE_ADAPTER);
    }

    function _executedActions(uint256 executedProposalId)
        internal
        view
        returns (address[] memory executedTargets, bytes[] memory executedCalldatas)
    {
        assertEq(
            IGovernor.ProposalState.unwrap(governor.state(executedProposalId)),
            uint8(ProposalState.Executed),
            "Earlier proposal must be executed"
        );
        (executedTargets,,, executedCalldatas) = governor.getActions(executedProposalId);
    }

    function _executedRetryableCall(bytes memory data) internal pure returns (address to, bytes memory l2Calldata) {
        assertEq(bytes4(data), IArbitrumInbox.createRetryableTicket.selector, "Earlier retryable selector");
        uint256 maxSubmissionCost;
        address excessFeeRefundAddress;
        address callValueRefundAddress;
        uint256 gasLimit;
        uint256 maxFeePerGas;
        (to,, maxSubmissionCost, excessFeeRefundAddress, callValueRefundAddress, gasLimit, maxFeePerGas, l2Calldata) =
            abi.decode(_args(data), (address, uint256, uint256, address, address, uint256, uint256, bytes));
        assertEq(maxSubmissionCost, MAX_SUBMISSION_COST, "Earlier retryable submission cost");
        assertEq(excessFeeRefundAddress, ALIASED_TIMELOCK, "Earlier retryable fee refund address");
        assertEq(callValueRefundAddress, ALIASED_TIMELOCK, "Earlier retryable call value refund address");
        assertEq(gasLimit, RETRYABLE_GAS_LIMIT, "Earlier retryable gas limit");
        assertEq(maxFeePerGas, MAX_FEE_PER_GAS, "Earlier retryable max fee per gas");
    }

    function _executedForwardedCall(
        bytes memory data,
        address crossChainAccount
    )
        internal
        pure
        returns (address forwardTarget, bytes memory forwardData)
    {
        assertEq(bytes4(data), ICrossDomainMessenger.sendMessage.selector, "Earlier messenger selector");
        (address messageTarget, bytes memory message, uint32 minGasLimit) =
            abi.decode(_args(data), (address, bytes, uint32));
        assertEq(messageTarget, crossChainAccount, "Earlier message must use the same CrossChainAccount");
        assertEq(minGasLimit, OP_MIN_GAS_LIMIT, "Earlier message min gas limit");
        assertEq(bytes4(message), ICrossChainAccount.forward.selector, "Earlier CrossChainAccount selector");
        (forwardTarget, forwardData) = abi.decode(_args(message), (address, bytes));
    }

    function _executedWormholeCall(
        bytes memory data,
        uint256 index,
        address receiver,
        uint16 chainId
    )
        internal
        pure
        returns (address remoteTarget, bytes memory remoteCalldata)
    {
        assertEq(bytes4(data), IUniswapWormholeMessageSender.sendMessage.selector, "Earlier Wormhole selector");
        (
            address[] memory remoteTargets,
            uint256[] memory remoteValues,
            bytes[] memory remoteCalldatas,
            address executedReceiver,
            uint16 executedChainId
        ) = abi.decode(_args(data), (address[], uint256[], bytes[], address, uint16));
        assertEq(executedReceiver, receiver, "Wormhole receiver differs from the executed route");
        assertEq(executedChainId, chainId, "Wormhole chain ID differs from the executed route");
        assertEq(remoteValues[index], 0, "Earlier Wormhole value");
        return (remoteTargets[index], remoteCalldatas[index]);
    }

    function _executedPolygonCall(bytes memory data)
        internal
        pure
        returns (address remoteTarget, bytes memory remoteCalldata)
    {
        assertEq(bytes4(data), IFxRoot.sendMessageToChild.selector, "Earlier FxRoot selector");
        (address receiver, bytes memory message) = abi.decode(_args(data), (address, bytes));
        assertEq(receiver, POLYGON_ETHEREUM_PROXY, "Earlier FxRoot receiver must be the EthereumProxy");
        (address[] memory remoteTargets, bytes[] memory remoteCalldatas,) =
            abi.decode(message, (address[], bytes[], uint256[]));
        return (remoteTargets[0], remoteCalldatas[0]);
    }

    function _assertInstalled(address target, bytes memory data, address poolManager, address adapter) internal pure {
        assertEq(target, poolManager, "Earlier action must target the PoolManager from the description");
        assertEq(
            bytes4(data), IPoolManager.setProtocolFeeController.selector, "Earlier action must set the fee controller"
        );
        assertEq(abi.decode(_args(data), (address)), adapter, "Adapter differs from the installed fee controller");
    }

    function _assertBridgesServeTheirChains() internal view {
        _assertInboxChain(ARBITRUM_INBOX, ARBITRUM_BRIDGE, ARBITRUM_CHAIN_ID);
        _assertInboxChain(ROBINHOOD_INBOX, ROBINHOOD_BRIDGE, ROBINHOOD_CHAIN_ID);
        assertEq(
            IL1BridgeViews(IL1BridgeViews(address(BASE_MESSENGER)).systemConfig()).l2ChainId(),
            BASE_CHAIN_ID,
            "Base messenger must serve Base"
        );
        assertEq(
            IL1BridgeViews(IL1BridgeViews(address(OPTIMISM_MESSENGER)).systemConfig()).l2ChainId(),
            OPTIMISM_CHAIN_ID,
            "OP messenger must serve OP Mainnet"
        );
        assertEq(IL1BridgeViews(address(POLYGON_FX_ROOT)).fxChild(), POLYGON_FX_CHILD, "FxRoot child");
        assertEq(IL1BridgeViews(address(POLYGON_FX_ROOT)).stateSender(), POLYGON_STATE_SENDER, "FxRoot state sender");
        assertEq(IL1BridgeViews(WORMHOLE_CORE).chainId(), ETHEREUM_WORMHOLE_CHAIN_ID, "Wormhole core chain");
    }

    function _assertInboxChain(IArbitrumInbox inbox, address bridge, uint256 chainId) internal view {
        assertEq(IL1BridgeViews(address(inbox)).bridge(), bridge, "Inbox bridge");
        assertEq(IL1BridgeViews(IL1BridgeViews(bridge).rollup()).chainId(), chainId, "Inbox must serve its chain");
    }

    function _assertEthereumConfiguration() internal view {
        assertEq(
            ETHEREUM_NEW_V4_FEE_POLICY.rulesets(HOOKED_STATIC_FEE_KEY),
            address(0),
            "Hooked static fee pools must have no ruleset"
        );
        assertEq(
            ETHEREUM_NEW_V4_FEE_POLICY.rulesets(AGGREGATOR_RULESET_KEY),
            ETHEREUM_AGGREGATOR_RULESET,
            "Aggregator ruleset key mismatch"
        );
        IV4AggregatorHookRuleset aggregator = IV4AggregatorHookRuleset(ETHEREUM_AGGREGATOR_RULESET);
        assertEq(aggregator.owner(), address(timelock), "Timelock must own the aggregator ruleset");
        assertEq(aggregator.VOLATILE_PAIR_FEE(), AGGREGATOR_VOLATILE_PIPS, "Aggregator volatile fee must be 10bp");
        assertEq(aggregator.STABLE_PAIR_FEE(), AGGREGATOR_STABLE_PIPS, "Aggregator stable fee must be 3bp");

        IV4StaticCurveRuleset curve = IV4StaticCurveRuleset(ETHEREUM_HOOKLESS_RULESET);
        IV4StaticCurveRuleset current = IV4StaticCurveRuleset(ETHEREUM_CURRENT_V4_FEE_POLICY);
        uint256 buckets = curve.feeBucketsLength();
        assertEq(buckets, current.feeBucketsLength(), "Hookless curve bucket count");
        for (uint256 i = 0; i < buckets; i++) {
            (uint24 newFloor, uint24 newAlpha, uint32 newBeta) = curve.feeBucket(i);
            (uint24 oldFloor, uint24 oldAlpha, uint32 oldBeta) = current.feeBucket(i);
            assertEq(newFloor, oldFloor, "Hookless curve floor");
            assertEq(newAlpha, oldAlpha, "Hookless curve alpha");
            assertEq(newBeta, oldBeta, "Hookless curve beta");
        }
    }

    function _assertSetPolicy(bytes memory data, address policy) internal pure {
        assertEq(data.length, 4 + 32, "setPolicy calldata length");
        assertEq(bytes4(data), IV4FeeAdapter.setPolicy.selector, "setPolicy selector");
        assertEq(abi.decode(_args(data), (address)), policy, "setPolicy argument");
    }

    function _assertRetryableTicket(bytes memory data, uint256 value, address adapter) internal pure {
        assertEq(bytes4(data), IArbitrumInbox.createRetryableTicket.selector, "Retryable selector");
        (
            address to,
            uint256 l2CallValue,
            uint256 maxSubmissionCost,
            address excessFeeRefundAddress,
            address callValueRefundAddress,
            uint256 gasLimit,
            uint256 maxFeePerGas,
            bytes memory l2Calldata
        ) = abi.decode(_args(data), (address, uint256, uint256, address, address, uint256, uint256, bytes));
        assertEq(to, adapter, "Retryable destination must be the adapter");
        assertEq(l2CallValue, 0, "Retryable L2 call value");
        assertEq(maxSubmissionCost, MAX_SUBMISSION_COST, "Retryable submission cost");
        assertEq(excessFeeRefundAddress, ALIASED_TIMELOCK, "Retryable fee refund address");
        assertEq(callValueRefundAddress, ALIASED_TIMELOCK, "Retryable call value refund address");
        assertEq(gasLimit, RETRYABLE_GAS_LIMIT, "Retryable gas limit");
        assertEq(maxFeePerGas, MAX_FEE_PER_GAS, "Retryable max fee per gas");
        assertEq(value, maxSubmissionCost + gasLimit * maxFeePerGas, "Retryable ETH must cover submission and gas");
        _assertSetPolicy(l2Calldata, L2_NEW_V4_FEE_POLICY);
    }

    function _assertOpStackMessage(bytes memory data, address crossChainAccount, address adapter) internal pure {
        assertEq(bytes4(data), ICrossDomainMessenger.sendMessage.selector, "Messenger selector");
        (address messageTarget, bytes memory message, uint32 minGasLimit) =
            abi.decode(_args(data), (address, bytes, uint32));
        assertEq(messageTarget, crossChainAccount, "Messenger target must be the CrossChainAccount");
        assertEq(minGasLimit, OP_MIN_GAS_LIMIT, "Messenger min gas limit");
        assertEq(bytes4(message), ICrossChainAccount.forward.selector, "CrossChainAccount selector");
        (address forwardTarget, bytes memory forwardData) = abi.decode(_args(message), (address, bytes));
        assertEq(forwardTarget, adapter, "Forwarded target must be the adapter");
        _assertSetPolicy(forwardData, L2_NEW_V4_FEE_POLICY);
    }

    function _assertWormholeMessage(
        bytes memory data,
        address adapter,
        address receiver,
        uint16 chainId
    )
        internal
        pure
    {
        assertEq(bytes4(data), IUniswapWormholeMessageSender.sendMessage.selector, "Wormhole selector");
        (
            address[] memory remoteTargets,
            uint256[] memory remoteValues,
            bytes[] memory remoteCalldatas,
            address messageReceiver,
            uint16 receiverChainId
        ) = abi.decode(_args(data), (address[], uint256[], bytes[], address, uint16));
        assertEq(messageReceiver, receiver, "Wormhole receiver");
        assertEq(receiverChainId, chainId, "Wormhole chain ID");
        _assertRemoteSetPolicy(remoteTargets, remoteValues, remoteCalldatas, adapter);
    }

    function _assertPolygonMessage(bytes memory data) internal pure {
        assertEq(bytes4(data), IFxRoot.sendMessageToChild.selector, "FxRoot selector");
        (address receiver, bytes memory message) = abi.decode(_args(data), (address, bytes));
        assertEq(receiver, POLYGON_ETHEREUM_PROXY, "FxRoot receiver must be the EthereumProxy");
        (address[] memory remoteTargets, bytes[] memory remoteCalldatas, uint256[] memory remoteValues) =
            abi.decode(message, (address[], bytes[], uint256[]));
        _assertRemoteSetPolicy(remoteTargets, remoteValues, remoteCalldatas, POLYGON_V4_FEE_ADAPTER);
    }

    function _assertRemoteSetPolicy(
        address[] memory remoteTargets,
        uint256[] memory remoteValues,
        bytes[] memory remoteCalldatas,
        address adapter
    )
        internal
        pure
    {
        assertEq(remoteTargets.length, 1, "Remote target count");
        assertEq(remoteValues.length, 1, "Remote value count");
        assertEq(remoteCalldatas.length, 1, "Remote calldata count");
        assertEq(remoteTargets[0], adapter, "Remote target must be the adapter");
        assertEq(remoteValues[0], 0, "Remote value");
        _assertSetPolicy(remoteCalldatas[0], L2_NEW_V4_FEE_POLICY);
    }

    function _assertRetryableLogs(
        Vm.Log[] memory logs,
        IArbitrumInbox inbox,
        address bridge,
        address adapter
    )
        internal
        pure
    {
        bytes memory l2Calldata = _setPolicyCalldata(L2_NEW_V4_FEE_POLICY);
        bytes memory ticket = abi.encodePacked(
            uint256(uint160(adapter)),
            uint256(0),
            RETRYABLE_TICKET_VALUE,
            MAX_SUBMISSION_COST,
            uint256(uint160(ALIASED_TIMELOCK)),
            uint256(uint160(ALIASED_TIMELOCK)),
            RETRYABLE_GAS_LIMIT,
            MAX_FEE_PER_GAS,
            l2Calldata.length,
            l2Calldata
        );
        Vm.Log memory delivered = _onlyLog(logs, address(inbox), IArbitrumInbox.InboxMessageDelivered.selector);
        assertEq(abi.decode(delivered.data, (bytes)), ticket, "Retryable ticket payload mismatch");

        Vm.Log memory enqueued = _onlyLog(logs, bridge, BRIDGE_MESSAGE_DELIVERED);
        assertEq(enqueued.topics[1], delivered.topics[1], "Bridge and Inbox message numbers differ");
        (address deliveredBy, uint8 kind, address l2Sender, bytes32 dataHash,,) =
            abi.decode(enqueued.data, (address, uint8, address, bytes32, uint256, uint64));
        assertEq(deliveredBy, address(inbox), "Bridge message must come from the Inbox");
        assertEq(kind, RETRYABLE_MESSAGE_KIND, "Bridge message must be a retryable ticket");
        assertEq(l2Sender, ALIASED_TIMELOCK, "L2 sender must be the aliased Timelock");
        assertEq(dataHash, keccak256(ticket), "Bridge message hash mismatch");
    }

    function _assertOpStackLog(
        Vm.Log[] memory logs,
        ICrossDomainMessenger messenger,
        address crossChainAccount,
        address adapter
    )
        internal
        view
    {
        Vm.Log memory sent = _onlyLog(logs, address(messenger), ICrossDomainMessenger.SentMessage.selector);
        assertEq(sent.topics[1], _topic(crossChainAccount), "SentMessage target must be the CrossChainAccount");
        (address sender, bytes memory message,, uint256 gasLimit) =
            abi.decode(sent.data, (address, bytes, uint256, uint256));
        assertEq(sender, address(timelock), "SentMessage sender must be the Timelock");
        assertEq(message, _forwardCalldata(adapter), "SentMessage payload mismatch");
        assertEq(gasLimit, OP_MIN_GAS_LIMIT, "SentMessage gas limit");
    }

    function _assertWormholeLogs(Vm.Log[] memory logs) internal view {
        Vm.Log[] memory published = _findLogs(logs, WORMHOLE_CORE, LOG_MESSAGE_PUBLISHED);
        Vm.Log[] memory sent =
            _findLogs(logs, address(WORMHOLE_SENDER), IUniswapWormholeMessageSender.MessageSent.selector);
        assertEq(published.length, 2, "Wormhole must publish two messages");
        assertEq(sent.length, 2, "Wormhole sender must emit two messages");
        _assertWormholeLog(
            published[0],
            sent[0],
            _wormholePayload(BNB_V4_FEE_ADAPTER, BNB_WORMHOLE_RECEIVER, BNB_WORMHOLE_CHAIN_ID),
            BNB_WORMHOLE_RECEIVER,
            wormholeSequenceBefore
        );
        _assertWormholeLog(
            published[1],
            sent[1],
            _wormholePayload(ARC_V4_FEE_ADAPTER, ARC_WORMHOLE_RECEIVER, ARC_WORMHOLE_CHAIN_ID),
            ARC_WORMHOLE_RECEIVER,
            wormholeSequenceBefore + 1
        );
    }

    function _assertWormholeLog(
        Vm.Log memory published,
        Vm.Log memory sent,
        bytes memory payload,
        address receiver,
        uint64 sequence
    )
        internal
        pure
    {
        assertEq(published.topics[1], _topic(address(WORMHOLE_SENDER)), "Wormhole emitter must be the sender");
        (uint64 publishedSequence,, bytes memory publishedPayload, uint8 consistencyLevel) =
            abi.decode(published.data, (uint64, uint32, bytes, uint8));
        assertEq(publishedSequence, sequence, "Wormhole sequence must follow the sender's last message");
        assertEq(consistencyLevel, WORMHOLE_CONSISTENCY_LEVEL, "Wormhole consistency level must be 1");
        assertEq(publishedPayload, payload, "Wormhole published payload mismatch");
        assertEq(sent.topics[1], _topic(receiver), "MessageSent receiver mismatch");
        assertEq(abi.decode(sent.data, (bytes)), payload, "MessageSent payload mismatch");
    }

    function _assertPolygonLog(Vm.Log[] memory logs) internal view {
        Vm.Log memory synced = _onlyLog(logs, POLYGON_STATE_SENDER, STATE_SYNCED);
        assertEq(synced.topics[2], _topic(POLYGON_FX_CHILD), "StateSynced receiver must be FxChild");
        assertEq(
            abi.decode(synced.data, (bytes)),
            abi.encode(address(timelock), POLYGON_ETHEREUM_PROXY, _polygonPayload()),
            "StateSynced payload mismatch"
        );
    }

    function _samplePools() internal pure returns (PoolKey[] memory keys, uint8[] memory kinds) {
        address usdc = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
        address usdt = 0xdAC17F958D2ee523a2206206994597C13D831ec7;
        address wbtc = 0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599;
        address stablePairHook = 0x0000113dCf4ADd69999Fad8F20F2b63F979bfcC0;
        keys = new PoolKey[](13);
        kinds = new uint8[](13);
        (keys[0], kinds[0]) = (PoolKey(address(0), wbtc, 500, 10, address(0)), UNCHANGED_CURVE);
        (keys[1], kinds[1]) =
        (
            PoolKey(
                address(0),
                0xA27EC0006e59f245217Ff08CD52A7E8b169E62D2,
                500,
                10,
                0xd53006d1e3110fD319a79AEEc4c527a0d265E080
            ),
            UNCHANGED_CURVE
        );
        (keys[2], kinds[2]) =
        (
            PoolKey(
                address(0),
                0x862b05Fdd86d398943aC5E12223067765EF68870,
                3000,
                60,
                0xd7E29382e7E3aC4B3E976F56fa013c8206A86000
            ),
            NEW_CURVE
        );
        (keys[3], kinds[3]) = (PoolKey(usdc, usdt, DYNAMIC_FEE, 1, stablePairHook), STABLE_PAIR);
        (keys[4], kinds[4]) =
        (PoolKey(usdc, 0xe343167631d89B6Ffc58B88d6b7fB0228795491D, DYNAMIC_FEE, 1, stablePairHook), STABLE_PAIR);
        (keys[5], kinds[5]) =
        (PoolKey(address(0), usdc, DYNAMIC_FEE, 4, 0x000022Ec4eBD6b12294396E852E4C3876b253Cc0), VOLATILE_PAIR);
        (keys[6], kinds[6]) =
        (PoolKey(address(0), usdc, 0, 1, 0xf149d23648fCD6a6a136144758692D1Fdb4Ee888), AGGREGATOR_VOLATILE);
        (keys[7], kinds[7]) =
        (
            PoolKey(
                address(0), 0xf1C9acDc66974dFB6dEcB12aA385b9cD01190E38, 0, 1, 0xf18d71aFe8Df82BA1eE6A13a34b8a50E85c0e888
            ),
            AGGREGATOR_STABLE
        );
        (keys[8], kinds[8]) =
        (PoolKey(address(0), usdc, 0, 1, 0xf19f72A96B35672Db566f980dA06e3A986b56888), AGGREGATOR_VOLATILE);
        (keys[9], kinds[9]) = (PoolKey(usdc, usdt, 0, 1, 0xF1BDF3C498F7505a65a5c31a18545aE14479E888), AGGREGATOR_STABLE);
        (keys[10], kinds[10]) =
        (
            PoolKey(
                address(0), 0xbf5495Efe5DB9ce00f80364C8B423567e58d2110, 0, 1, 0xF1A6e5b0012dC52AAddf55FD1D9DDd93DA56A888
            ),
            NO_FEE
        );
        (keys[11], kinds[11]) =
        (PoolKey(address(0), wbtc, DYNAMIC_FEE, 10, 0x9F7C0D898d94aEd87b8fCCBe77D419c9677728c0), NO_FEE);
        (keys[12], kinds[12]) =
        (
            PoolKey(
                0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2,
                usdt,
                DYNAMIC_FEE,
                10,
                0xF80069Bdd00905035d0cA7660EdA4717776d2888
            ),
            NO_FEE
        );
    }

    function _recordSampleFees() internal {
        (PoolKey[] memory keys,) = _samplePools();
        delete sampleFeesBefore;
        for (uint256 i = 0; i < keys.length; i++) {
            assertGt(uint160(_slot0(keys[i])), 0, "Sample pool must be initialized");
            sampleFeesBefore.push(ETHEREUM_V4_FEE_ADAPTER.getFee(keys[i]));
        }
    }

    function _assertSampleFeePushes() internal {
        (PoolKey[] memory keys, uint8[] memory kinds) = _samplePools();
        vm.prank(FEE_PUSHER);
        ETHEREUM_V4_FEE_ADAPTER.batchTriggerFeeUpdate(keys);
        for (uint256 i = 0; i < keys.length; i++) {
            uint24 perDirection = _expectedFee(keys[i], kinds[i]);
            uint24 expected = (perDirection << 12) | perDirection;
            string memory index = vm.toString(i);
            assertEq(ETHEREUM_V4_FEE_ADAPTER.getFee(keys[i]), expected, string.concat("New fee of sample ", index));
            assertEq(uint24(_slot0(keys[i]) >> 184), expected, string.concat("Pushed fee of sample ", index));
            if (kinds[i] == UNCHANGED_CURVE) {
                assertEq(expected, sampleFeesBefore[i], string.concat("Fee must not change for sample ", index));
            }
        }
    }

    function _expectedFee(PoolKey memory key, uint8 kind) internal view returns (uint24) {
        IV4StaticCurveRuleset curve = IV4StaticCurveRuleset(ETHEREUM_HOOKLESS_RULESET);
        if (kind == UNCHANGED_CURVE || kind == NEW_CURVE) return curve.getFeeForLpFee(key.fee) & 0xFFF;
        if (kind == STABLE_PAIR) {
            (, uint24 optimalFee,,) = IStablePairHookConfig(key.hooks).feeConfig(_poolId(key));
            return curve.getFeeForLpFee(optimalFee) & 0xFFF;
        }
        if (kind == VOLATILE_PAIR) {
            (uint24 restingSpread,,,,,,,,,) = IVolatilePairHookConfig(key.hooks).feeConfig(_poolId(key));
            return curve.getFeeForLpFee(restingSpread / 2) & 0xFFF;
        }
        if (kind == NO_FEE) return 0;
        uint24 target = kind == AGGREGATOR_STABLE ? AGGREGATOR_STABLE_PIPS : AGGREGATOR_VOLATILE_PIPS;
        return target / IAggregatorHookFees(key.hooks).protocolFeeMultiplier();
    }

    function _poolId(PoolKey memory key) internal pure returns (bytes32) {
        return keccak256(abi.encode(key));
    }

    function _slot0(PoolKey memory key) internal view returns (uint256) {
        return uint256(vm.load(address(ETHEREUM_POOL_MANAGER), keccak256(abi.encode(_poolId(key), uint256(6)))));
    }

    function _findLogs(
        Vm.Log[] memory logs,
        address emitter,
        bytes32 topic
    )
        internal
        pure
        returns (Vm.Log[] memory found)
    {
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (_matches(logs[i], emitter, topic)) count++;
        }
        found = new Vm.Log[](count);
        count = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (_matches(logs[i], emitter, topic)) found[count++] = logs[i];
        }
    }

    function _onlyLog(Vm.Log[] memory logs, address emitter, bytes32 topic) internal pure returns (Vm.Log memory) {
        Vm.Log[] memory found = _findLogs(logs, emitter, topic);
        assertEq(found.length, 1, "Expected exactly one matching log");
        return found[0];
    }

    function _matches(Vm.Log memory entry, address emitter, bytes32 topic) internal pure returns (bool) {
        return entry.emitter == emitter && entry.topics.length > 0 && entry.topics[0] == topic;
    }

    function _topic(address account) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(account)));
    }

    function _args(bytes memory data) internal pure returns (bytes memory args) {
        args = new bytes(data.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = data[i + 4];
        }
    }

    function _isProposalSubmitted() public pure override returns (bool) {
        return true;
    }

    function dirPath() public pure override returns (string memory) {
        return "src/uniswap/proposals/proposal-104-upgrade-v4-fee-system";
    }
}
