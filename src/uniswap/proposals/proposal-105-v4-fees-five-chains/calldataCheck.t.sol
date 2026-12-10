// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Vm } from "@forge-std/src/Vm.sol";
import { UNI_Governance } from "@uniswap/uniswap.t.sol";
import { IArbitrumInbox } from "@uniswap/interfaces/IArbitrumInbox.sol";
import {
    ICrossChainAccount,
    ICrossDomainMessenger,
    IUniswapWormholeMessageSender
} from "@uniswap/interfaces/ICrossChainGovernance.sol";
import { IGovernor } from "@uniswap/interfaces/IGovernor.sol";
import { IPoolManager } from "@uniswap/interfaces/IPoolManager.sol";
import { IStablePairHook } from "@uniswap/interfaces/IStablePairHook.sol";

interface IOpSystemConfig {
    function l2ChainId() external view returns (uint256);
    function l1CrossDomainMessenger() external view returns (address);
    function optimismPortal() external view returns (address);
}

interface IOpL1Messenger is ICrossDomainMessenger {
    function OTHER_MESSENGER() external view returns (address);
    function PORTAL() external view returns (address);
    function systemConfig() external view returns (IOpSystemConfig);
    function messageNonce() external view returns (uint256);
    function baseGas(bytes calldata message, uint32 minGasLimit) external view returns (uint64);
}

interface IOpL2Messenger {
    function relayMessage(
        uint256 nonce,
        address sender,
        address target,
        uint256 value,
        uint256 minGasLimit,
        bytes calldata message
    )
        external
        payable;
}

interface IOpPortal {
    event TransactionDeposited(address indexed from, address indexed to, uint256 indexed version, bytes opaqueData);

    function depositTransaction(
        address to,
        uint256 value,
        uint64 gasLimit,
        bool isCreation,
        bytes calldata data
    )
        external
        payable;
    function systemConfig() external view returns (address);
}

interface IOwned {
    function transferOwnership(address newOwner) external;
}

interface IArbitrumRollup {
    function chainId() external view returns (uint256);
}

interface IArbitrumBridge {
    event MessageDelivered(
        uint256 indexed messageIndex,
        bytes32 indexed beforeInboxAcc,
        address inbox,
        uint8 kind,
        address sender,
        bytes32 messageDataHash,
        uint256 baseFeeL1,
        uint64 timestamp
    );

    function allowedDelayedInboxes(address inbox) external view returns (bool);
    function delayedMessageCount() external view returns (uint256);
    function rollup() external view returns (IArbitrumRollup);
}

interface IArbitrumInboxViews is IArbitrumInbox {
    function bridge() external view returns (IArbitrumBridge);
    function calculateRetryableSubmissionFee(uint256 dataLength, uint256 baseFee) external view returns (uint256);
}

contract Proposal_UNI_105_V4_Fees_Five_Chains_Test is UNI_Governance {
    struct OpChain {
        IOpL1Messenger messenger;
        uint256 chainId;
        address crossChainAccount;
        address poolManager;
    }

    struct RetryableTicket {
        address to;
        uint256 l2CallValue;
        uint256 maxSubmissionCost;
        address excessFeeRefundAddress;
        address callValueRefundAddress;
        uint256 gasLimit;
        uint256 maxFeePerGas;
        bytes data;
    }

    uint256 constant expectedProposalId = 105;

    IOpL1Messenger public constant CELO_MESSENGER = IOpL1Messenger(0x1AC1181fc4e4F877963680587AEAa2C90D7EbB95);
    uint256 public constant CELO_CHAIN_ID = 42_220;
    address public constant CELO_CROSS_CHAIN_ACCOUNT = 0x044aAF330d7fD6AE683EEc5c1C1d1fFf5196B6b7;
    address public constant CELO_POOL_MANAGER = 0x288dc841A52FCA2707c6947B3A777c5E56cd87BC;

    IOpL1Messenger public constant SONEIUM_MESSENGER = IOpL1Messenger(0x9CF951E3F74B644e621b36Ca9cea147a78D4c39f);
    uint256 public constant SONEIUM_CHAIN_ID = 1868;
    address public constant SONEIUM_CROSS_CHAIN_ACCOUNT = 0x044aAF330d7fD6AE683EEc5c1C1d1fFf5196B6b7;
    address public constant SONEIUM_POOL_MANAGER = 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32;

    IOpL1Messenger public constant XLAYER_MESSENGER = IOpL1Messenger(0xF94B553F3602a03931e5D10CaB343C0968D793e3);
    uint256 public constant XLAYER_CHAIN_ID = 196;
    address public constant XLAYER_CROSS_CHAIN_ACCOUNT = 0x044aAF330d7fD6AE683EEc5c1C1d1fFf5196B6b7;
    address public constant XLAYER_POOL_MANAGER = 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32;

    IOpL1Messenger public constant WORLDCHAIN_MESSENGER = IOpL1Messenger(0xf931a81D18B1766d15695ffc7c1920a62b7e710a);
    uint256 public constant WORLDCHAIN_CHAIN_ID = 480;
    address public constant WORLDCHAIN_CROSS_CHAIN_ACCOUNT = 0xcb2436774C3e191c85056d248EF4260ce5f27A9D;
    address public constant WORLDCHAIN_POOL_MANAGER = 0xb1860D529182ac3BC1F51Fa2ABd56662b7D13f33;

    IOpL1Messenger public constant ZORA_MESSENGER = IOpL1Messenger(0xdC40a14d9abd6F410226f1E6de71aE03441ca506);
    uint256 public constant ZORA_CHAIN_ID = 7_777_777;
    address public constant ZORA_CROSS_CHAIN_ACCOUNT = 0x36eEC182D0B24Df3DC23115D64DB521A93D5154f;
    address public constant ZORA_POOL_MANAGER = 0x0575338e4C17006aE181B47900A84404247CA30f;

    address public constant V4_FEE_ADAPTER = 0x69c4Dcc759Af0DDfa9bD884494F17F67ff53A51E;
    address public constant L2_CROSS_DOMAIN_MESSENGER = 0x4200000000000000000000000000000000000007;
    uint256 public constant OP_MESSAGE_VALUE = 0;
    uint256 public constant OP_DEPOSIT_VERSION = 0;

    IArbitrumInboxViews public constant ARBITRUM_INBOX =
        IArbitrumInboxViews(0x4Dbd4fc535Ac27206064B68FfCf827b0A60BAB3f);
    address public constant ARBITRUM_BRIDGE = 0x8315177aB297bA92A06054cE80a67Ed4DBd7ed3a;
    uint256 public constant ARBITRUM_CHAIN_ID = 42_161;
    uint256 public constant ARBITRUM_CALL_INDEX = 5;
    uint8 public constant RETRYABLE_MESSAGE_KIND = 9;
    address public constant ALIASED_TIMELOCK = 0x2BAD8182C09F50c8318d769245beA52C32Be46CD;
    address public constant L1_TO_L2_ALIAS_OFFSET = 0x1111000000000000000000000000000000001111;

    // Bridge parameters from the merged Proposal 100 review, checked against its executed actions below
    uint32 public constant OP_MIN_GAS_LIMIT = 200_000;
    uint256 public constant L2_CALL_VALUE = 0;
    uint256 public constant MAX_SUBMISSION_COST = 10_000_000_000_000_000;
    uint256 public constant RETRYABLE_GAS_LIMIT = 200_000;
    uint256 public constant MAX_FEE_PER_GAS = 100_000_000;
    uint256 public constant RETRYABLE_TICKET_VALUE = MAX_SUBMISSION_COST + RETRYABLE_GAS_LIMIT * MAX_FEE_PER_GAS;
    uint256 public constant PROPOSAL_100_ID = 100;
    uint256 public constant PROPOSAL_100_ARBITRUM_INDEX = 1;
    uint256 public constant PROPOSAL_100_BASE_INDEX = 2;
    uint256 public constant PROPOSAL_95_ID = 95;
    uint256 public constant PROPOSAL_96_ID = 96;
    uint256 public constant PROPOSAL_98_ID = 98;
    uint16 public constant CELO_WORMHOLE_CHAIN_ID = 14;

    address public constant STABLE_PAIR_HOOK = 0x630e9CaC0ffF557Bd3A01DAa111ed253c771Bcc0;
    address public constant ARBITRUM_USDG = 0x004B506865409877C9fA29bfb1ebA929984B9bbC;
    address public constant ARBITRUM_USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;
    uint24 public constant DYNAMIC_FEE_FLAG = 0x800000;
    bytes32 public constant POOL_ID_TS1 = 0x52b42d5f1e4a0d4bce86667bb069cf257e512d98ce617f549f6e4fbb0bee41e6;
    int24 public constant TS1_TICK_SPACING = 1;
    bytes32 public constant POOL_ID_TS2 = 0xa3f30a5e5c37d1119a6f6149a16827c181efe513938c5dea88213d00f14c4e51;
    int24 public constant TS2_TICK_SPACING = 2;
    uint24 public constant NEW_OPTIMAL_FEE_E6 = 7;

    // Current values from feeConfig(poolId) on Arbitrum; the proposal keeps them and only sets optimalFeeE6 to 7
    uint24 public constant TS1_K = 16_653_011;
    uint8 public constant TS1_TARGET_MULTIPLIER = 100;
    uint160 public constant TS1_REFERENCE_SQRT_PRICE_X96 = 79_228_162_514_264_337_593_543_950_336;
    uint24 public constant TS2_K = 16_653_011;
    uint8 public constant TS2_TARGET_MULTIPLIER = 100;
    uint160 public constant TS2_REFERENCE_SQRT_PRICE_X96 = 79_228_162_514_264_337_593_543_950_336;

    uint256[5] private opNoncesBefore;
    uint256 private delayedMessagesBefore;
    uint256 private bridgeBalanceBefore;
    uint256 private governorBalanceBefore;
    uint256 private timelockBalanceBefore;

    function _selectFork() public override {
        vm.createSelectFork({ blockNumber: 26_601_700, urlOrAlias: "mainnet" });
    }

    function _proposer() public pure override returns (address) {
        return 0x927c7fD078FC406059957a691c21F6E0fC4A959C; // ul.eek.eth
    }

    function _beforeProposal() public override {
        assertEq(proposalId, expectedProposalId, "Proposal ID mismatch");
        _assertActionsMatchGovernor();
        _assertProposalRecord();
        _assertOnchainPayloads();
        _assertBridgeParameters();
        _assertProposal100Precedent();
        _assertGovernancePrecedent();

        OpChain[5] memory chains = _opChains();
        for (uint256 i = 0; i < chains.length; i++) {
            _assertOpChain(chains[i]);
            opNoncesBefore[i] = chains[i].messenger.messageNonce();
        }

        IArbitrumBridge bridge = ARBITRUM_INBOX.bridge();
        assertEq(address(bridge), ARBITRUM_BRIDGE, "Inbox must enqueue into the Arbitrum One bridge");
        assertEq(bridge.rollup().chainId(), ARBITRUM_CHAIN_ID, "Bridge must belong to Arbitrum One");
        assertTrue(bridge.allowedDelayedInboxes(address(ARBITRUM_INBOX)), "Bridge must accept the Inbox");
        delayedMessagesBefore = bridge.delayedMessageCount();
        bridgeBalanceBefore = ARBITRUM_BRIDGE.balance;

        governorBalanceBefore = address(governor).balance;
        timelockBalanceBefore = address(timelock).balance;
        // The executor supplies the ticket ETH through execute(); the harness funds the Governor instead
        vm.deal(address(governor), governorBalanceBefore + RETRYABLE_TICKET_VALUE);
        vm.recordLogs();
    }

    function _generateCallData()
        public
        override
        returns (address[] memory, uint256[] memory, string[] memory, bytes[] memory, string memory)
    {
        targets = new address[](6);
        values = new uint256[](6);
        calldatas = new bytes[](6);
        signatures = new string[](6);

        OpChain[5] memory chains = _opChains();
        for (uint256 i = 0; i < chains.length; i++) {
            targets[i] = address(chains[i].messenger);
            calldatas[i] = _opStackMessage(chains[i].crossChainAccount, chains[i].poolManager);
        }

        targets[ARBITRUM_CALL_INDEX] = address(ARBITRUM_INBOX);
        values[ARBITRUM_CALL_INDEX] = RETRYABLE_TICKET_VALUE;
        calldatas[ARBITRUM_CALL_INDEX] = _stablePairRetryableTicket();

        proposalId = expectedProposalId;
        description = getDescriptionFromMarkdown();

        return (targets, values, signatures, calldatas, description);
    }

    function _afterExecution() public override {
        assertEq(address(governor).balance, governorBalanceBefore, "Governor must spend exactly the ticket value");
        assertEq(address(timelock).balance, timelockBalanceBefore, "Timelock must not keep the ticket ETH");
        assertEq(
            ARBITRUM_BRIDGE.balance,
            bridgeBalanceBefore + RETRYABLE_TICKET_VALUE,
            "Arbitrum bridge must receive the ticket value"
        );

        Vm.Log[] memory logs = vm.getRecordedLogs();
        OpChain[5] memory chains = _opChains();
        for (uint256 i = 0; i < chains.length; i++) {
            _assertMessageSent(logs, chains[i], opNoncesBefore[i]);
            _assertDepositEmitted(logs, chains[i], opNoncesBefore[i]);
        }
        _assertTicketDelivered(logs);
        _assertOnlyExpectedEmitters(logs, chains);
    }

    function _opChains() internal pure returns (OpChain[5] memory chains) {
        chains[0] = OpChain(CELO_MESSENGER, CELO_CHAIN_ID, CELO_CROSS_CHAIN_ACCOUNT, CELO_POOL_MANAGER);
        chains[1] = OpChain(SONEIUM_MESSENGER, SONEIUM_CHAIN_ID, SONEIUM_CROSS_CHAIN_ACCOUNT, SONEIUM_POOL_MANAGER);
        chains[2] = OpChain(XLAYER_MESSENGER, XLAYER_CHAIN_ID, XLAYER_CROSS_CHAIN_ACCOUNT, XLAYER_POOL_MANAGER);
        chains[3] = OpChain(
            WORLDCHAIN_MESSENGER, WORLDCHAIN_CHAIN_ID, WORLDCHAIN_CROSS_CHAIN_ACCOUNT, WORLDCHAIN_POOL_MANAGER
        );
        chains[4] = OpChain(ZORA_MESSENGER, ZORA_CHAIN_ID, ZORA_CROSS_CHAIN_ACCOUNT, ZORA_POOL_MANAGER);
    }

    function _setControllerCalldata() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IPoolManager.setProtocolFeeController.selector, V4_FEE_ADAPTER);
    }

    function _forwardCalldata(address poolManager) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(ICrossChainAccount.forward.selector, poolManager, _setControllerCalldata());
    }

    function _opStackMessage(address crossChainAccount, address poolManager) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ICrossDomainMessenger.sendMessage.selector,
            crossChainAccount,
            _forwardCalldata(poolManager),
            OP_MIN_GAS_LIMIT
        );
    }

    function _poolIds() internal pure returns (bytes32[] memory poolIds) {
        poolIds = new bytes32[](2);
        poolIds[0] = POOL_ID_TS1;
        poolIds[1] = POOL_ID_TS2;
    }

    function _feeConfigs() internal pure returns (IStablePairHook.StableFeeConfig[] memory configs) {
        configs = new IStablePairHook.StableFeeConfig[](2);
        configs[0] = IStablePairHook.StableFeeConfig({
            k: TS1_K,
            optimalFeeE6: NEW_OPTIMAL_FEE_E6,
            targetMultiplier: TS1_TARGET_MULTIPLIER,
            referenceSqrtPriceX96: TS1_REFERENCE_SQRT_PRICE_X96
        });
        configs[1] = IStablePairHook.StableFeeConfig({
            k: TS2_K,
            optimalFeeE6: NEW_OPTIMAL_FEE_E6,
            targetMultiplier: TS2_TARGET_MULTIPLIER,
            referenceSqrtPriceX96: TS2_REFERENCE_SQRT_PRICE_X96
        });
    }

    function _batchUpdateFeeConfigCalldata() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IStablePairHook.batchUpdateFeeConfig.selector, _poolIds(), _feeConfigs());
    }

    function _stablePairRetryableTicket() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            IArbitrumInbox.createRetryableTicket.selector,
            STABLE_PAIR_HOOK,
            L2_CALL_VALUE,
            MAX_SUBMISSION_COST,
            ALIASED_TIMELOCK,
            ALIASED_TIMELOCK,
            RETRYABLE_GAS_LIMIT,
            MAX_FEE_PER_GAS,
            _batchUpdateFeeConfigCalldata()
        );
    }

    function _assertActionsMatchGovernor() internal view {
        (
            address[] memory onchainTargets,
            uint256[] memory onchainValues,
            string[] memory onchainSignatures,
            bytes[] memory onchainCalldatas
        ) = governor.getActions(expectedProposalId);

        assertEq(onchainTargets.length, targets.length, "Action count mismatch");
        assertEq(onchainValues.length, targets.length, "Value count mismatch");
        assertEq(onchainSignatures.length, targets.length, "Signature count mismatch");
        assertEq(onchainCalldatas.length, targets.length, "Calldata count mismatch");
        for (uint256 i = 0; i < targets.length; i++) {
            string memory index = vm.toString(i);
            assertEq(onchainTargets[i], targets[i], string.concat("On-chain target mismatch at index ", index));
            assertEq(onchainValues[i], values[i], string.concat("On-chain value mismatch at index ", index));
            assertEq(onchainSignatures[i], signatures[i], string.concat("On-chain signature mismatch at index ", index));
            assertEq(onchainCalldatas[i], calldatas[i], string.concat("On-chain calldata mismatch at index ", index));
        }
    }

    function _assertProposalRecord() internal view {
        (, address onchainProposer,,,,,,, bool canceled, bool executed) = governor.proposals(expectedProposalId);
        assertEq(onchainProposer, proposer, "Proposer mismatch");
        assertFalse(canceled, "Proposal must not be canceled");
        assertFalse(executed, "Proposal must not be executed yet");
        assertEq(timelock.admin(), address(governor), "Governor must administer the Timelock");
    }

    function _assertOnchainPayloads() internal view {
        (,,, bytes[] memory onchainCalldatas) = governor.getActions(expectedProposalId);
        OpChain[5] memory chains = _opChains();
        for (uint256 i = 0; i < chains.length; i++) {
            _assertOpStackPayload(onchainCalldatas[i], chains[i]);
        }
        _assertRetryablePayload(onchainCalldatas[ARBITRUM_CALL_INDEX]);
    }

    function _assertOpStackPayload(bytes memory callData, OpChain memory chain) internal pure {
        assertEq(bytes4(callData), ICrossDomainMessenger.sendMessage.selector, "sendMessage selector mismatch");
        (address receiver, bytes memory message, uint32 minGasLimit) =
            abi.decode(_stripSelector(callData), (address, bytes, uint32));
        assertEq(receiver, chain.crossChainAccount, "Message receiver mismatch");
        assertEq(minGasLimit, OP_MIN_GAS_LIMIT, "Message gas limit mismatch");

        assertEq(bytes4(message), ICrossChainAccount.forward.selector, "forward selector mismatch");
        (address forwardTarget, bytes memory forwardData) = abi.decode(_stripSelector(message), (address, bytes));
        assertEq(forwardTarget, chain.poolManager, "Forwarded target mismatch");
        assertEq(bytes4(forwardData), IPoolManager.setProtocolFeeController.selector, "Forwarded selector mismatch");
        assertEq(abi.decode(_stripSelector(forwardData), (address)), V4_FEE_ADAPTER, "Forwarded controller mismatch");
        assertEq(forwardData, _setControllerCalldata(), "Forwarded calldata mismatch");
    }

    function _assertRetryablePayload(bytes memory callData) internal pure {
        assertEq(
            bytes4(callData), IArbitrumInbox.createRetryableTicket.selector, "createRetryableTicket selector mismatch"
        );
        RetryableTicket memory ticket = _decodeRetryableTicket(callData);
        assertEq(ticket.to, STABLE_PAIR_HOOK, "Ticket destination mismatch");
        assertEq(ticket.l2CallValue, L2_CALL_VALUE, "Ticket L2 call value mismatch");
        assertEq(ticket.maxSubmissionCost, MAX_SUBMISSION_COST, "Ticket maxSubmissionCost mismatch");
        assertEq(ticket.excessFeeRefundAddress, ALIASED_TIMELOCK, "Ticket fee refund address mismatch");
        assertEq(ticket.callValueRefundAddress, ALIASED_TIMELOCK, "Ticket call value refund address mismatch");
        assertEq(ticket.gasLimit, RETRYABLE_GAS_LIMIT, "Ticket gas limit mismatch");
        assertEq(ticket.maxFeePerGas, MAX_FEE_PER_GAS, "Ticket maxFeePerGas mismatch");

        assertEq(
            bytes4(ticket.data), IStablePairHook.batchUpdateFeeConfig.selector, "batchUpdateFeeConfig selector mismatch"
        );
        (bytes32[] memory poolIds, IStablePairHook.StableFeeConfig[] memory configs) =
            abi.decode(_stripSelector(ticket.data), (bytes32[], IStablePairHook.StableFeeConfig[]));
        bytes32[] memory expectedPoolIds = _poolIds();
        IStablePairHook.StableFeeConfig[] memory expectedConfigs = _feeConfigs();
        assertEq(poolIds.length, expectedPoolIds.length, "Pool count mismatch");
        assertEq(configs.length, expectedConfigs.length, "Fee config count mismatch");
        for (uint256 i = 0; i < expectedPoolIds.length; i++) {
            assertEq(poolIds[i], expectedPoolIds[i], "Pool ID mismatch");
            _assertFeeConfig(configs[i], expectedConfigs[i]);
        }
        assertEq(ticket.data, _batchUpdateFeeConfigCalldata(), "Ticket L2 calldata mismatch");
    }

    function _assertFeeConfig(
        IStablePairHook.StableFeeConfig memory actual,
        IStablePairHook.StableFeeConfig memory expected
    )
        internal
        pure
    {
        assertEq(actual.k, expected.k, "Fee config k mismatch");
        assertEq(actual.optimalFeeE6, expected.optimalFeeE6, "Fee config optimalFeeE6 mismatch");
        assertEq(actual.targetMultiplier, expected.targetMultiplier, "Fee config targetMultiplier mismatch");
        assertEq(
            actual.referenceSqrtPriceX96, expected.referenceSqrtPriceX96, "Fee config referenceSqrtPriceX96 mismatch"
        );
    }

    function _assertBridgeParameters() internal view {
        assertEq(ALIASED_TIMELOCK, _applyL1ToL2Alias(address(timelock)), "Incorrect L2 alias of the Timelock");
        assertEq(ALIASED_TIMELOCK.code.length, 0, "Inbox would re-alias a refund address that has L1 code");
        assertGt(block.basefee, 0, "Fork must carry an L1 base fee");
        assertGe(
            MAX_SUBMISSION_COST,
            ARBITRUM_INBOX.calculateRetryableSubmissionFee(_batchUpdateFeeConfigCalldata().length, block.basefee),
            "maxSubmissionCost must cover the retryable submission fee"
        );
        assertEq(POOL_ID_TS1, _poolId(TS1_TICK_SPACING), "POOL_ID_TS1 is not the USDG/USDC tick-spacing-1 pool");
        assertEq(POOL_ID_TS2, _poolId(TS2_TICK_SPACING), "POOL_ID_TS2 is not the USDG/USDC tick-spacing-2 pool");
    }

    function _assertProposal100Precedent() internal view {
        assertEq(
            IGovernor.ProposalState.unwrap(governor.state(PROPOSAL_100_ID)),
            uint8(ProposalState.Executed),
            "Proposal 100 must be executed"
        );
        (address[] memory precedentTargets,,, bytes[] memory precedentCalldatas) = governor.getActions(PROPOSAL_100_ID);
        assertEq(precedentTargets[PROPOSAL_100_ARBITRUM_INDEX], address(ARBITRUM_INBOX), "Proposal 100 ticket target");
        RetryableTicket memory precedent = _decodeRetryableTicket(precedentCalldatas[PROPOSAL_100_ARBITRUM_INDEX]);
        assertEq(precedent.l2CallValue, L2_CALL_VALUE, "L2 call value differs from Proposal 100");
        assertEq(precedent.maxSubmissionCost, MAX_SUBMISSION_COST, "maxSubmissionCost differs from Proposal 100");
        assertEq(precedent.gasLimit, RETRYABLE_GAS_LIMIT, "Retryable gas limit differs from Proposal 100");
        assertEq(precedent.maxFeePerGas, MAX_FEE_PER_GAS, "maxFeePerGas differs from Proposal 100");

        bytes memory precedentMessage = precedentCalldatas[PROPOSAL_100_BASE_INDEX];
        assertEq(bytes4(precedentMessage), ICrossDomainMessenger.sendMessage.selector, "Proposal 100 Base message");
        (,, uint32 precedentMinGasLimit) = abi.decode(_stripSelector(precedentMessage), (address, bytes, uint32));
        assertEq(precedentMinGasLimit, OP_MIN_GAS_LIMIT, "OP gas limit differs from Proposal 100");
    }

    function _assertGovernancePrecedent() internal view {
        uint256[3] memory precedents = [PROPOSAL_95_ID, PROPOSAL_96_ID, PROPOSAL_98_ID];
        for (uint256 i = 0; i < precedents.length; i++) {
            assertEq(
                IGovernor.ProposalState.unwrap(governor.state(precedents[i])),
                uint8(ProposalState.Executed),
                "Precedent proposal must be executed"
            );
        }
        assertTrue(
            _messagedAccount(PROPOSAL_95_ID, CELO_MESSENGER, CELO_CROSS_CHAIN_ACCOUNT),
            "Proposal 95 did not message the Celo account through this messenger"
        );
        assertTrue(
            _messagedAccount(PROPOSAL_95_ID, WORLDCHAIN_MESSENGER, WORLDCHAIN_CROSS_CHAIN_ACCOUNT),
            "Proposal 95 did not message the World Chain account through this messenger"
        );
        assertTrue(
            _messagedAccount(PROPOSAL_95_ID, ZORA_MESSENGER, ZORA_CROSS_CHAIN_ACCOUNT),
            "Proposal 95 did not message the Zora account through this messenger"
        );
        assertTrue(
            _wormholeOwnershipTransfer(
                PROPOSAL_96_ID, CELO_WORMHOLE_CHAIN_ID, CELO_POOL_MANAGER, CELO_CROSS_CHAIN_ACCOUNT
            ),
            "Proposal 96 did not give the Celo PoolManager to the Celo account"
        );
        assertTrue(
            _depositedOwnershipTransfer(
                PROPOSAL_98_ID, SONEIUM_MESSENGER.PORTAL(), SONEIUM_POOL_MANAGER, SONEIUM_CROSS_CHAIN_ACCOUNT
            ),
            "Proposal 98 did not give the Soneium PoolManager to the Soneium account"
        );
        assertTrue(
            _depositedOwnershipTransfer(
                PROPOSAL_98_ID, XLAYER_MESSENGER.PORTAL(), XLAYER_POOL_MANAGER, XLAYER_CROSS_CHAIN_ACCOUNT
            ),
            "Proposal 98 did not give the X Layer PoolManager to the X Layer account"
        );
    }

    function _messagedAccount(uint256 id, IOpL1Messenger messenger, address account)
        internal
        view
        returns (bool found)
    {
        (address[] memory actionTargets,,, bytes[] memory actionCalldatas) = governor.getActions(id);
        for (uint256 i = 0; i < actionTargets.length; i++) {
            if (actionTargets[i] != address(messenger)) continue;
            if (bytes4(actionCalldatas[i]) != ICrossDomainMessenger.sendMessage.selector) continue;
            (address receiver,,) = abi.decode(_stripSelector(actionCalldatas[i]), (address, bytes, uint32));
            found = found || receiver == account;
        }
    }

    function _depositedOwnershipTransfer(
        uint256 id,
        address portal,
        address poolManager,
        address account
    )
        internal
        view
        returns (bool found)
    {
        bytes32 transfer = keccak256(abi.encodeWithSelector(IOwned.transferOwnership.selector, account));
        (address[] memory actionTargets,,, bytes[] memory actionCalldatas) = governor.getActions(id);
        for (uint256 i = 0; i < actionTargets.length; i++) {
            if (actionTargets[i] != portal) continue;
            if (bytes4(actionCalldatas[i]) != IOpPortal.depositTransaction.selector) continue;
            (address to,,,, bytes memory data) =
                abi.decode(_stripSelector(actionCalldatas[i]), (address, uint256, uint64, bool, bytes));
            found = found || (to == poolManager && keccak256(data) == transfer);
        }
    }

    function _wormholeOwnershipTransfer(
        uint256 id,
        uint16 wormholeChainId,
        address poolManager,
        address account
    )
        internal
        view
        returns (bool found)
    {
        bytes32 transfer = keccak256(abi.encodeWithSelector(IOwned.transferOwnership.selector, account));
        (,,, bytes[] memory actionCalldatas) = governor.getActions(id);
        for (uint256 i = 0; i < actionCalldatas.length; i++) {
            if (bytes4(actionCalldatas[i]) != IUniswapWormholeMessageSender.sendMessage.selector) continue;
            (address[] memory l2Targets,, bytes[] memory l2Calldatas,, uint16 chainId) =
                abi.decode(_stripSelector(actionCalldatas[i]), (address[], uint256[], bytes[], address, uint16));
            if (chainId != wormholeChainId) continue;
            for (uint256 j = 0; j < l2Targets.length; j++) {
                found = found || (l2Targets[j] == poolManager && keccak256(l2Calldatas[j]) == transfer);
            }
        }
    }

    function _assertOpChain(OpChain memory chain) internal view {
        IOpSystemConfig systemConfig = chain.messenger.systemConfig();
        assertEq(systemConfig.l2ChainId(), chain.chainId, "Messenger serves another L2 chain");
        assertEq(
            systemConfig.l1CrossDomainMessenger(), address(chain.messenger), "SystemConfig names another messenger"
        );
        assertEq(chain.messenger.PORTAL(), systemConfig.optimismPortal(), "Messenger and SystemConfig portals differ");
        assertEq(
            IOpPortal(chain.messenger.PORTAL()).systemConfig(),
            address(systemConfig),
            "Portal names another SystemConfig"
        );
        assertEq(chain.messenger.OTHER_MESSENGER(), L2_CROSS_DOMAIN_MESSENGER, "Messenger must target the L2 messenger");
    }

    function _assertOnlyExpectedEmitters(Vm.Log[] memory logs, OpChain[5] memory chains) internal view {
        for (uint256 i = 0; i < logs.length; i++) {
            address emitter = logs[i].emitter;
            bool expected = emitter == address(governor) || emitter == address(timelock)
                || emitter == address(ARBITRUM_INBOX) || emitter == ARBITRUM_BRIDGE;
            for (uint256 j = 0; j < chains.length; j++) {
                expected =
                    expected || emitter == address(chains[j].messenger) || emitter == chains[j].messenger.PORTAL();
            }
            assertTrue(expected, string.concat("Unexpected event emitter ", vm.toString(emitter)));
        }
    }

    function _assertMessageSent(Vm.Log[] memory logs, OpChain memory chain, uint256 nonce) internal view {
        Vm.Log memory sent = _onlyLog(logs, address(chain.messenger), ICrossDomainMessenger.SentMessage.selector);
        assertEq(sent.topics[1], _addressTopic(chain.crossChainAccount), "SentMessage target mismatch");
        assertEq(
            sent.data,
            abi.encode(address(timelock), _forwardCalldata(chain.poolManager), nonce, uint256(OP_MIN_GAS_LIMIT)),
            "SentMessage payload mismatch"
        );
        assertEq(chain.messenger.messageNonce(), nonce + 1, "Messenger nonce must advance by one");
    }

    function _assertDepositEmitted(Vm.Log[] memory logs, OpChain memory chain, uint256 nonce) internal view {
        bytes memory message = _forwardCalldata(chain.poolManager);
        Vm.Log memory deposit = _onlyLog(logs, chain.messenger.PORTAL(), IOpPortal.TransactionDeposited.selector);
        assertEq(deposit.topics[1], _addressTopic(_applyL1ToL2Alias(address(chain.messenger))), "Deposit sender");
        assertEq(deposit.topics[2], _addressTopic(L2_CROSS_DOMAIN_MESSENGER), "Deposit target mismatch");
        assertEq(uint256(deposit.topics[3]), OP_DEPOSIT_VERSION, "Deposit version mismatch");

        bytes memory relay = abi.encodeWithSelector(
            IOpL2Messenger.relayMessage.selector,
            nonce,
            address(timelock),
            chain.crossChainAccount,
            OP_MESSAGE_VALUE,
            uint256(OP_MIN_GAS_LIMIT),
            message
        );
        assertEq(
            abi.decode(deposit.data, (bytes)),
            abi.encodePacked(
                OP_MESSAGE_VALUE, OP_MESSAGE_VALUE, chain.messenger.baseGas(message, OP_MIN_GAS_LIMIT), false, relay
            ),
            "Deposit payload mismatch"
        );
    }

    function _assertTicketDelivered(Vm.Log[] memory logs) internal view {
        bytes memory l2Calldata = _batchUpdateFeeConfigCalldata();
        bytes memory ticketData = abi.encodePacked(
            uint256(uint160(STABLE_PAIR_HOOK)),
            L2_CALL_VALUE,
            RETRYABLE_TICKET_VALUE,
            MAX_SUBMISSION_COST,
            uint256(uint160(ALIASED_TIMELOCK)),
            uint256(uint160(ALIASED_TIMELOCK)),
            RETRYABLE_GAS_LIMIT,
            MAX_FEE_PER_GAS,
            l2Calldata.length,
            l2Calldata
        );
        Vm.Log memory delivered = _onlyLog(logs, address(ARBITRUM_INBOX), IArbitrumInbox.InboxMessageDelivered.selector);
        assertEq(uint256(delivered.topics[1]), delayedMessagesBefore, "Inbox message number mismatch");
        assertEq(abi.decode(delivered.data, (bytes)), ticketData, "Retryable ticket payload mismatch");

        Vm.Log memory enqueued = _onlyLog(logs, ARBITRUM_BRIDGE, IArbitrumBridge.MessageDelivered.selector);
        assertEq(uint256(enqueued.topics[1]), delayedMessagesBefore, "Bridge message index mismatch");
        (address inbox, uint8 kind, address sender, bytes32 dataHash,,) =
            abi.decode(enqueued.data, (address, uint8, address, bytes32, uint256, uint64));
        assertEq(inbox, address(ARBITRUM_INBOX), "Bridge message inbox mismatch");
        assertEq(kind, RETRYABLE_MESSAGE_KIND, "Bridge message kind mismatch");
        assertEq(sender, ALIASED_TIMELOCK, "L2 sender must be the aliased Timelock");
        assertEq(dataHash, keccak256(ticketData), "Bridge message hash mismatch");
        assertEq(
            IArbitrumBridge(ARBITRUM_BRIDGE).delayedMessageCount(),
            delayedMessagesBefore + 1,
            "Bridge must enqueue exactly one message"
        );
    }

    function _decodeRetryableTicket(bytes memory callData) internal pure returns (RetryableTicket memory ticket) {
        (
            ticket.to,
            ticket.l2CallValue,
            ticket.maxSubmissionCost,
            ticket.excessFeeRefundAddress,
            ticket.callValueRefundAddress,
            ticket.gasLimit,
            ticket.maxFeePerGas,
            ticket.data
        ) = abi.decode(_stripSelector(callData), (address, uint256, uint256, address, address, uint256, uint256, bytes));
    }

    function _onlyLog(Vm.Log[] memory logs, address emitter, bytes32 topic)
        internal
        pure
        returns (Vm.Log memory found)
    {
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == emitter && logs[i].topics.length > 0 && logs[i].topics[0] == topic) {
                found = logs[i];
                count++;
            }
        }
        assertEq(count, 1, "Expected exactly one matching bridge log");
    }

    function _poolId(int24 tickSpacing) internal pure returns (bytes32) {
        return keccak256(abi.encode(ARBITRUM_USDG, ARBITRUM_USDC, DYNAMIC_FEE_FLAG, tickSpacing, STABLE_PAIR_HOOK));
    }

    function _stripSelector(bytes memory callData) internal pure returns (bytes memory args) {
        args = new bytes(callData.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = callData[i + 4];
        }
    }

    function _addressTopic(address account) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(account)));
    }

    function _applyL1ToL2Alias(address l1Address) internal pure returns (address l2Alias) {
        unchecked {
            l2Alias = address(uint160(l1Address) + uint160(L1_TO_L2_ALIAS_OFFSET));
        }
    }

    function _isProposalSubmitted() public pure override returns (bool) {
        return true;
    }

    function dirPath() public pure override returns (string memory) {
        return "src/uniswap/proposals/proposal-105-v4-fees-five-chains";
    }
}
