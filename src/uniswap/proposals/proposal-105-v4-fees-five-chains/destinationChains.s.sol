// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Test } from "@forge-std/src/Test.sol";
import { Vm } from "@forge-std/src/Vm.sol";
import { console2 } from "@forge-std/src/console2.sol";
import { IArbitrumInbox } from "@uniswap/interfaces/IArbitrumInbox.sol";
import {
    ICrossChainAccount,
    ICrossDomainMessenger,
    IUniswapWormholeMessageSender
} from "@uniswap/interfaces/ICrossChainGovernance.sol";
import { IGovernor } from "@uniswap/interfaces/IGovernor.sol";
import { IPoolManager } from "@uniswap/interfaces/IPoolManager.sol";
import { ITokenJar } from "@uniswap/interfaces/ITokenJar.sol";
import { IV2Factory } from "@uniswap/interfaces/IV2Factory.sol";

interface IL2PoolManager {
    struct PoolKey {
        address currency0;
        address currency1;
        uint24 fee;
        int24 tickSpacing;
        address hooks;
    }

    struct SwapParams {
        bool zeroForOne;
        int256 amountSpecified;
        uint160 sqrtPriceLimitX96;
    }

    function owner() external view returns (address);
    function extsload(bytes32 slot) external view returns (bytes32);
    function protocolFeesAccrued(address currency) external view returns (uint256);
    function unlock(bytes calldata data) external returns (bytes memory);
    function swap(PoolKey memory key, SwapParams memory params, bytes calldata hookData) external returns (int256);
    function sync(address currency) external;
    function settle() external payable returns (uint256);
    function take(address currency, address to, uint256 amount) external;
}

interface IL2V4FeeAdapter {
    struct CollectParams {
        address currency;
        uint256 amount;
    }

    function owner() external view returns (address);
    function POOL_MANAGER() external view returns (address);
    function TOKEN_JAR() external view returns (address);
    function policy() external view returns (address);
    function feeSetter() external view returns (address);
    function poolOverrides(bytes32 poolId) external view returns (uint24);
    function getFee(IL2PoolManager.PoolKey memory key) external view returns (uint24);
    function triggerFeeUpdate(IL2PoolManager.PoolKey calldata key) external;
    function batchTriggerFeeUpdate(IL2PoolManager.PoolKey[] calldata keys) external;
    function collect(CollectParams[] calldata params) external;
}

interface IL2V4FeePolicy {
    function owner() external view returns (address);
    function feeSetter() external view returns (address);
    function defaultFee() external view returns (uint24);
    function rulesets(address hook) external view returns (address);
    function computeFee(IL2PoolManager.PoolKey calldata key) external view returns (uint24);
}

interface IL2StaticCurveRuleset {
    function feeBucketsLength() external view returns (uint256);
    function feeBucket(uint256 index) external view returns (uint24, uint24, uint32);
}

interface IL2AggregatorRuleset {
    function owner() external view returns (address);
    function VOLATILE_PAIR_FEE() external view returns (uint24);
    function STABLE_PAIR_FEE() external view returns (uint24);
    function isStablePair(address currencyA, address currencyB) external view returns (bool);
}

interface IL2AggregatorHook {
    function protocolFeeMultiplier() external view returns (uint24);
    function pollTokenJar() external returns (address);
}

interface IL2CrossChainAccount {
    function messenger() external view returns (address);
    function l1Owner() external view returns (address);
}

interface IL2CrossDomainMessenger {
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
    function successfulMessages(bytes32 msgHash) external view returns (bool);
    function failedMessages(bytes32 msgHash) external view returns (bool);
    function otherMessenger() external view returns (address);
    function xDomainMessageSender() external view returns (address);
}

interface IL2L1CrossDomainMessenger {
    function portal() external view returns (address);
}

interface IL2OptimismPortal {
    function depositTransaction(
        address to,
        uint256 value,
        uint64 gasLimit,
        bool isCreation,
        bytes memory data
    )
        external
        payable;
}

interface IL2ArbitrumInbox {
    function bridge() external view returns (address);
    function calculateRetryableSubmissionFee(uint256 dataLength, uint256 baseFee) external view returns (uint256);
}

interface IL2StablePairHook {
    struct StableFeeConfig {
        uint24 k;
        uint24 optimalFeeE6;
        uint8 targetMultiplier;
        uint160 referenceSqrtPriceX96;
    }

    function batchUpdateFeeConfig(bytes32[] calldata poolIds, StableFeeConfig[] calldata feeConfigs) external;
    function feeConfig(bytes32 poolId) external view returns (uint24, uint24, uint8, uint160);
    function feeState(bytes32 poolId) external view returns (uint40, uint160, uint40);
    function hasRole(bytes32 role, address account) external view returns (bool);
}

interface IL2ERC20 {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @notice Delivers every bridged action of Uniswap Proposal 105 on a fork of its destination chain and checks the
/// effects. Needs MAINNET_RPC_URL plus CELO, SONEIUM, XLAYER, WORLDCHAIN, ZORA and ARBITRUM _RPC_URL variables.
contract Proposal_UNI_105_Destination_Chains is Test {
    struct OpAction {
        address l1Messenger;
        address account;
        address poolManager;
        address adapter;
        uint32 minGasLimit;
        bytes message;
    }

    struct Deposit {
        address from;
        uint256 mint;
        uint256 value;
        uint64 gasLimit;
        bool isCreation;
        bytes data;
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

    struct OpChain {
        string name;
        string rpcEnv;
        uint256 chainId;
        uint256 forkBlock;
        uint256 actionIndex;
        address account;
        bool legacyAccount;
        address poolManager;
    }

    IGovernor internal constant GOVERNOR = IGovernor(0x408ED6354d4973f66138C91495F2f2FCbd8724C3);
    address internal constant TIMELOCK = 0x1a9C8182C09F50C8318d769245beA52c32BE35BC;
    uint160 internal constant ALIAS_OFFSET = uint160(0x1111000000000000000000000000000000001111);
    uint256 internal constant PROPOSAL_ID = 105;

    address internal constant L2_MESSENGER = 0x4200000000000000000000000000000000000007;
    address internal constant V4_FEE_ADAPTER = 0x69c4Dcc759Af0DDfa9bD884494F17F67ff53A51E;
    address internal constant V4_FEE_POLICY = 0xEDC9e34066CbeA0CE9876f7E96E341aB6565Be91;
    address internal constant HOOKLESS_RULESET = 0x69580532C07D3229881B9A5c61fceE9F961f03F2;
    address internal constant AGGREGATOR_RULESET = 0xbcab543AECEF93f88171b9C8B36f8E963fb702a0;
    address internal constant STABLE_PAIR_RULESET = 0xc072f9960D846BF738784A7386FB32B7addAe009;
    address internal constant VOLATILE_PAIR_RULESET = 0x4cc891ae83917C685d0A3FD5626446A7Ef8E8308;
    address internal constant AGGREGATOR_KEY = address(uint160(uint256(keccak256("AGGREGATOR"))));
    address internal constant NATIVE_MATH_KEY = address(1);
    uint24 internal constant VOLATILE_PAIR_FEE = 1000;
    uint24 internal constant STABLE_PAIR_FEE = 300;
    uint32 internal constant OP_MIN_GAS_LIMIT = 200_000;
    uint24 internal constant DYNAMIC_FEE = 0x800000;
    uint256 internal constant POOLS_SLOT = 6;
    uint160 internal constant MIN_SQRT_PRICE = 4_295_128_739;
    uint160 internal constant MAX_SQRT_PRICE = 1_461_446_703_485_210_103_287_273_052_203_988_822_378_723_970_342;
    address internal constant SWAPPER = address(0x5A0B);
    bytes32 internal constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    // StablePair and VolatilePair hook proxies live on Ethereum, Arbitrum, X Layer and Robinhood Chain.
    address internal constant ARB_XLAYER_STABLE_PAIR_HOOK = 0x630e9CaC0ffF557Bd3A01DAa111ed253c771Bcc0;
    address internal constant ETH_STABLE_PAIR_HOOK = 0x0000113dCf4ADd69999Fad8F20F2b63F979bfcC0;
    address internal constant ETH_VOLATILE_PAIR_HOOK = 0x000022Ec4eBD6b12294396E852E4C3876b253Cc0;
    address internal constant RH_STABLE_PAIR_HOOK = 0xd061f665d1c4816787FCeAa168FA66c59d3Abcc0;
    address internal constant RH_VOLATILE_PAIR_HOOK = 0x987E330F00B79864a07FE81dFaC344D0078ABCC0;

    address internal constant CELO_L1_MESSENGER = 0x1AC1181fc4e4F877963680587AEAa2C90D7EbB95;
    address internal constant SONEIUM_L1_MESSENGER = 0x9CF951E3F74B644e621b36Ca9cea147a78D4c39f;
    address internal constant XLAYER_L1_MESSENGER = 0xF94B553F3602a03931e5D10CaB343C0968D793e3;
    address internal constant WORLD_L1_MESSENGER = 0xf931a81D18B1766d15695ffc7c1920a62b7e710a;
    address internal constant ZORA_L1_MESSENGER = 0xdC40a14d9abd6F410226f1E6de71aE03441ca506;

    address internal constant OP_ACCOUNT = 0x044aAF330d7fD6AE683EEc5c1C1d1fFf5196B6b7;
    address internal constant WORLD_ACCOUNT = 0xcb2436774C3e191c85056d248EF4260ce5f27A9D;
    address internal constant ZORA_ACCOUNT = 0x36eEC182D0B24Df3DC23115D64DB521A93D5154f;

    address internal constant CELO_POOL_MANAGER = 0x288dc841A52FCA2707c6947B3A777c5E56cd87BC;
    address internal constant SONEIUM_XLAYER_POOL_MANAGER = 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32;
    address internal constant WORLD_POOL_MANAGER = 0xb1860D529182ac3BC1F51Fa2ABd56662b7D13f33;
    address internal constant ZORA_POOL_MANAGER = 0x0575338e4C17006aE181B47900A84404247CA30f;

    // Pinned blocks from 2026-12-10; set <CHAIN>_FORK_BLOCK to fork elsewhere, since public RPCs keep little history.
    uint256 internal constant MAINNET_PINNED_BLOCK = 26_601_700;
    uint256 internal constant CELO_PINNED_BLOCK = 85_028_400;
    uint256 internal constant SONEIUM_PINNED_BLOCK = 31_897_200;
    uint256 internal constant XLAYER_PINNED_BLOCK = 78_160_100;
    uint256 internal constant WORLDCHAIN_PINNED_BLOCK = 38_796_700;
    uint256 internal constant ZORA_PINNED_BLOCK = 55_117_600;
    uint256 internal constant ARBITRUM_PINNED_BLOCK = 532_132_000;

    IArbitrumInbox internal constant ARBITRUM_INBOX = IArbitrumInbox(0x4Dbd4fc535Ac27206064B68FfCf827b0A60BAB3f);
    address internal constant ALIASED_TIMELOCK = 0x2BAD8182C09F50c8318d769245beA52C32Be46CD;
    IL2StablePairHook internal constant STABLE_PAIR_HOOK = IL2StablePairHook(ARB_XLAYER_STABLE_PAIR_HOOK);
    address internal constant STABLE_PAIR_HOOK_IMPLEMENTATION = 0x424e2f8D89eeaB51AF10669D149Fbd4BEB090000;
    address internal constant ARBITRUM_USDG = 0x004B506865409877C9fA29bfb1ebA929984B9bbC;
    address internal constant ARBITRUM_USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;
    bytes32 internal constant POOL_ID_TS1 = 0x52b42d5f1e4a0d4bce86667bb069cf257e512d98ce617f549f6e4fbb0bee41e6;
    bytes32 internal constant POOL_ID_TS2 = 0xa3f30a5e5c37d1119a6f6149a16827c181efe513938c5dea88213d00f14c4e51;
    bytes32 internal constant CONFIG_MANAGER_ROLE = keccak256("CONFIG_MANAGER_ROLE");
    uint256 internal constant UNDEFINED_DECAYING_FEE_E12 = 1e12 + 1;
    uint256 internal constant RETRYABLE_SUBMISSION_COST = 10_000_000_000_000_000;
    uint256 internal constant RETRYABLE_GAS_LIMIT = 200_000;
    uint256 internal constant RETRYABLE_MAX_FEE_PER_GAS = 100_000_000;

    bytes32 internal constant TRANSACTION_DEPOSITED = keccak256("TransactionDeposited(address,address,uint256,bytes)");
    bytes32 internal constant SENT_MESSAGE = keccak256("SentMessage(address,address,bytes,uint256,uint256)");
    bytes32 internal constant INBOX_MESSAGE_DELIVERED = keccak256("InboxMessageDelivered(uint256,bytes)");
    bytes32 internal constant BRIDGE_MESSAGE_DELIVERED =
        keccak256("MessageDelivered(uint256,bytes32,address,uint8,address,bytes32,uint256,uint64)");
    bytes32 internal constant RELAYED_MESSAGE = keccak256("RelayedMessage(bytes32)");
    bytes32 internal constant FEE_CONFIG_UPDATED = keccak256("FeeConfigUpdated(bytes32,(uint24,uint24,uint8,uint160))");

    mapping(uint256 actionIndex => OpAction) internal opActions;
    mapping(address l1Messenger => Deposit) internal deposits;
    mapping(address l1Messenger => address) internal proposalTokenJars;
    RetryableTicket internal ticket;
    bytes internal inboxMessage;
    address internal ticketL2Sender;
    uint256 internal arbitrumForkBlock;

    function run() external {
        _dispatchOnEthereum();
        _celo();
        _soneium();
        _xLayer();
        _worldChain();
        _zora();
        _arbitrum();
        console2.log("");
        console2.log("All six bridged actions of Proposal 105 executed on destination forks and checked.");
    }

    // Ethereum: read the live proposal, decode it and run the dispatch as the Timelock.

    function _dispatchOnEthereum() internal {
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"), _forkBlock("MAINNET", MAINNET_PINNED_BLOCK));
        console2.log("== Ethereum fork block", block.number);
        console2.log(
            "proposal 105 state (1 = Active)", uint256(IGovernor.ProposalState.unwrap(GOVERNOR.state(PROPOSAL_ID)))
        );

        (address[] memory targets, uint256[] memory values, string[] memory signatures, bytes[] memory calldatas) =
            GOVERNOR.getActions(PROPOSAL_ID);
        assertEq(targets.length, 6, "proposal 105 must have six actions");
        for (uint256 i; i < 6; ++i) {
            assertEq(bytes(signatures[i]).length, 0, "signature must be empty");
        }
        address[5] memory messengers = _l1Messengers();
        address[5] memory accounts = [OP_ACCOUNT, OP_ACCOUNT, OP_ACCOUNT, WORLD_ACCOUNT, ZORA_ACCOUNT];
        address[5] memory poolManagers = [
            CELO_POOL_MANAGER,
            SONEIUM_XLAYER_POOL_MANAGER,
            SONEIUM_XLAYER_POOL_MANAGER,
            WORLD_POOL_MANAGER,
            ZORA_POOL_MANAGER
        ];
        for (uint256 i; i < 5; ++i) {
            assertEq(targets[i], messengers[i], "unexpected L1 messenger");
            assertEq(values[i], 0, "OP Stack message must not carry ETH");
            OpAction memory action = _decodeOpAction(calldatas[i]);
            action.l1Messenger = targets[i];
            assertEq(action.account, accounts[i], "message target is not the chain CrossChainAccount");
            assertEq(action.poolManager, poolManagers[i], "forward target is not the chain PoolManager");
            assertEq(action.adapter, V4_FEE_ADAPTER, "new controller is not the V4FeeAdapter");
            assertEq(action.minGasLimit, OP_MIN_GAS_LIMIT, "unexpected minGasLimit");
            opActions[i] = action;
        }
        assertEq(targets[5], address(ARBITRUM_INBOX), "sixth action must target the Arbitrum Inbox");
        _decodeRetryable(calldatas[5]);
        assertEq(values[5], ticket.maxSubmissionCost + ticket.gasLimit * ticket.maxFeePerGas, "ticket value");

        for (uint256 m; m < 5; ++m) {
            proposalTokenJars[messengers[m]] = _tokenJarFromProposal95(messengers[m]);
            console2.log("proposal 95 TokenJar for L1 messenger", messengers[m], proposalTokenJars[messengers[m]]);
        }
        _checkCeloTokenJarInProposal96();
        _executeAsTimelock(targets, values, calldatas);
    }

    function _decodeOpAction(bytes memory callData) internal pure returns (OpAction memory action) {
        (bytes4 selector, bytes memory args) = _split(callData);
        assertEq(selector, ICrossDomainMessenger.sendMessage.selector, "not sendMessage");
        (action.account, action.message, action.minGasLimit) = abi.decode(args, (address, bytes, uint32));
        assertEq(
            callData,
            abi.encodeCall(ICrossDomainMessenger.sendMessage, (action.account, action.message, action.minGasLimit)),
            "non-canonical sendMessage encoding"
        );
        (bytes4 forwardSelector, bytes memory forwardArgs) = _split(action.message);
        assertEq(forwardSelector, ICrossChainAccount.forward.selector, "message is not forward");
        bytes memory inner;
        (action.poolManager, inner) = abi.decode(forwardArgs, (address, bytes));
        assertEq(
            action.message,
            abi.encodeCall(ICrossChainAccount.forward, (action.poolManager, inner)),
            "non-canonical forward encoding"
        );
        (bytes4 innerSelector, bytes memory innerArgs) = _split(inner);
        assertEq(innerSelector, IPoolManager.setProtocolFeeController.selector, "inner call");
        action.adapter = abi.decode(innerArgs, (address));
        assertEq(inner, abi.encodeCall(IPoolManager.setProtocolFeeController, (action.adapter)), "extra inner bytes");
    }

    function _decodeRetryable(bytes memory callData) internal {
        (bytes4 selector, bytes memory args) = _split(callData);
        assertEq(selector, IArbitrumInbox.createRetryableTicket.selector, "not createRetryableTicket");
        RetryableTicket memory t = abi.decode(abi.encodePacked(uint256(32), args), (RetryableTicket));
        assertEq(
            callData,
            abi.encodeCall(
                IArbitrumInbox.createRetryableTicket,
                (
                    t.to,
                    t.l2CallValue,
                    t.maxSubmissionCost,
                    t.excessFeeRefundAddress,
                    t.callValueRefundAddress,
                    t.gasLimit,
                    t.maxFeePerGas,
                    t.data
                )
            ),
            "non-canonical createRetryableTicket encoding"
        );
        assertEq(t.to, address(STABLE_PAIR_HOOK), "ticket target is not the StablePair hook");
        assertEq(t.l2CallValue, 0, "ticket must not send L2 call value");
        assertEq(t.maxSubmissionCost, RETRYABLE_SUBMISSION_COST, "maxSubmissionCost");
        assertEq(t.excessFeeRefundAddress, ALIASED_TIMELOCK, "excess fee refund address");
        assertEq(t.callValueRefundAddress, ALIASED_TIMELOCK, "call value refund address");
        assertEq(t.gasLimit, RETRYABLE_GAS_LIMIT, "ticket gasLimit");
        assertEq(t.maxFeePerGas, RETRYABLE_MAX_FEE_PER_GAS, "ticket maxFeePerGas");
        ticket = t;
    }

    function _tokenJarFromProposal95(address messenger) internal view returns (address jar) {
        (address[] memory targets,,, bytes[] memory calldatas) = GOVERNOR.getActions(95);
        address portal = IL2L1CrossDomainMessenger(messenger).portal();
        for (uint256 i; i < targets.length; ++i) {
            bytes memory l2Call = _l2CallFrom95(targets[i], calldatas[i], messenger, portal);
            if (l2Call.length < 4 || bytes4(l2Call) != IV2Factory.setFeeTo.selector) continue;
            assertEq(jar, address(0), "two setFeeTo calls for one chain");
            (, bytes memory args) = _split(l2Call);
            jar = abi.decode(args, (address));
        }
        assertTrue(jar != address(0), "no proposal 95 TokenJar for this chain");
    }

    function _l2CallFrom95(
        address target,
        bytes memory callData,
        address messenger,
        address portal
    )
        internal
        pure
        returns (bytes memory l2Call)
    {
        (bytes4 selector, bytes memory args) = _split(callData);
        if (target == messenger && selector == ICrossDomainMessenger.sendMessage.selector) {
            (, bytes memory message,) = abi.decode(args, (address, bytes, uint32));
            (, bytes memory forwardArgs) = _split(message);
            (, l2Call) = abi.decode(forwardArgs, (address, bytes));
        } else if (target == portal && selector == IL2OptimismPortal.depositTransaction.selector) {
            (,,,, l2Call) = abi.decode(args, (address, uint256, uint64, bool, bytes));
        }
    }

    function _checkCeloTokenJarInProposal96() internal view {
        (,,, bytes[] memory calldatas) = GOVERNOR.getActions(96);
        (bytes4 selector, bytes memory args) = _split(calldatas[0]);
        assertEq(selector, IUniswapWormholeMessageSender.sendMessage.selector, "96[0] is not a Wormhole message");
        (,, bytes[] memory datas,, uint16 wormholeChain) =
            abi.decode(args, (address[], uint256[], bytes[], address, uint16));
        assertEq(wormholeChain, 14, "96[0] is not for Celo");
        uint256 found;
        for (uint256 i; i < datas.length; ++i) {
            if (bytes4(datas[i]) != IV2Factory.setFeeTo.selector) continue;
            (, bytes memory feeToArgs) = _split(datas[i]);
            assertEq(abi.decode(feeToArgs, (address)), proposalTokenJars[CELO_L1_MESSENGER], "Celo TokenJar in 96");
            ++found;
        }
        assertEq(found, 1, "96[0] must set the Celo TokenJar once");
    }

    function _executeAsTimelock(address[] memory targets, uint256[] memory values, bytes[] memory calldatas) internal {
        uint256 submissionFee = IL2ArbitrumInbox(address(ARBITRUM_INBOX))
            .calculateRetryableSubmissionFee(ticket.data.length, block.basefee);
        console2.log("L1 basefee (wei)", block.basefee);
        console2.log("Arbitrum submission fee at this basefee (wei)", submissionFee);
        console2.log(
            "L1 basefee that exhausts maxSubmissionCost (gwei)",
            ticket.maxSubmissionCost * block.basefee / submissionFee / 1e9
        );
        assertGe(ticket.maxSubmissionCost, submissionFee, "maxSubmissionCost below the current submission fee");

        vm.deal(TIMELOCK, TIMELOCK.balance + values[5]);
        uint256 timelockBalance = TIMELOCK.balance;
        vm.recordLogs();
        for (uint256 i; i < targets.length; ++i) {
            vm.prank(TIMELOCK);
            (bool ok,) = targets[i].call{ value: values[i] }(calldatas[i]);
            assertTrue(ok, string.concat("L1 call reverted at index ", vm.toString(i)));
        }
        assertEq(TIMELOCK.balance, timelockBalance - values[5], "Timelock must spend exactly the ticket value");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < 5; ++i) {
            _checkSentMessage(logs, opActions[i]);
            _captureDeposit(logs, opActions[i]);
        }
        _captureTicket(logs);
    }

    function _checkSentMessage(Vm.Log[] memory logs, OpAction memory action) internal pure {
        uint256 found;
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].emitter != action.l1Messenger || !_hasTopic(logs[j], SENT_MESSAGE)) continue;
            (address sender, bytes memory message,, uint256 gasLimit) =
                abi.decode(logs[j].data, (address, bytes, uint256, uint256));
            assertEq(address(uint160(uint256(logs[j].topics[1]))), action.account, "SentMessage target");
            assertEq(sender, TIMELOCK, "SentMessage sender");
            assertEq(message, action.message, "SentMessage message");
            assertEq(gasLimit, action.minGasLimit, "SentMessage gasLimit");
            ++found;
        }
        assertEq(found, 1, "exactly one SentMessage per OP Stack action");
    }

    function _captureDeposit(Vm.Log[] memory logs, OpAction memory action) internal {
        address portal = IL2L1CrossDomainMessenger(action.l1Messenger).portal();
        address aliased = _alias(action.l1Messenger);
        uint256 found;
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].emitter != portal || !_hasTopic(logs[j], TRANSACTION_DEPOSITED)) continue;
            if (address(uint160(uint256(logs[j].topics[1]))) != aliased) continue;
            assertEq(address(uint160(uint256(logs[j].topics[2]))), L2_MESSENGER, "deposit is not to the L2 messenger");
            assertEq(uint256(logs[j].topics[3]), 0, "deposit version");
            Deposit memory d = _parseDeposit(abi.decode(logs[j].data, (bytes)));
            d.from = aliased;
            assertEq(d.mint, 0, "deposit mint");
            assertEq(d.value, 0, "deposit value");
            assertFalse(d.isCreation, "deposit creation flag");
            deposits[action.l1Messenger] = d;
            ++found;
        }
        assertEq(found, 1, "exactly one deposit per OP Stack action");
    }

    function _parseDeposit(bytes memory opaque) internal pure returns (Deposit memory d) {
        d.mint = uint256(bytes32(_slice(opaque, 0, 32)));
        d.value = uint256(bytes32(_slice(opaque, 32, 32)));
        d.gasLimit = uint64(bytes8(_slice(opaque, 64, 8)));
        d.isCreation = opaque[72] != 0;
        d.data = _slice(opaque, 73, opaque.length - 73);
    }

    function _captureTicket(Vm.Log[] memory logs) internal {
        address bridge = IL2ArbitrumInbox(address(ARBITRUM_INBOX)).bridge();
        bytes32 bridgeDataHash;
        uint256 found;
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].emitter == address(ARBITRUM_INBOX) && _hasTopic(logs[j], INBOX_MESSAGE_DELIVERED)) {
                inboxMessage = abi.decode(logs[j].data, (bytes));
                ++found;
            }
            if (logs[j].emitter == bridge && _hasTopic(logs[j], BRIDGE_MESSAGE_DELIVERED)) {
                uint8 kind;
                (, kind, ticketL2Sender, bridgeDataHash,,) =
                    abi.decode(logs[j].data, (address, uint8, address, bytes32, uint256, uint64));
                assertEq(kind, 9, "bridge message is not a retryable ticket");
            }
        }
        assertEq(found, 1, "exactly one retryable ticket");
        assertEq(bridgeDataHash, keccak256(inboxMessage), "bridge data hash");
        assertEq(ticketL2Sender, ALIASED_TIMELOCK, "retryable L2 sender is not the aliased Timelock");
        assertEq(ALIASED_TIMELOCK, _alias(TIMELOCK), "alias constant");

        bytes memory m = inboxMessage;
        assertEq(address(uint160(_word(m, 0))), ticket.to, "ticket to");
        assertEq(_word(m, 1), ticket.l2CallValue, "ticket l2CallValue");
        assertEq(_word(m, 2), ticket.maxSubmissionCost + ticket.gasLimit * ticket.maxFeePerGas, "ticket deposit");
        assertEq(_word(m, 3), ticket.maxSubmissionCost, "ticket maxSubmissionCost");
        assertEq(address(uint160(_word(m, 4))), ALIASED_TIMELOCK, "ticket excess fee refund");
        assertEq(address(uint160(_word(m, 5))), ALIASED_TIMELOCK, "ticket call value refund");
        assertEq(_word(m, 6), ticket.gasLimit, "ticket gasLimit");
        assertEq(_word(m, 7), ticket.maxFeePerGas, "ticket maxFeePerGas");
        assertEq(_slice(m, 9 * 32, _word(m, 8)), ticket.data, "ticket data");
    }

    // OP Stack legs.

    function _celo() internal {
        OpChain memory c = OpChain(
            "Celo",
            "CELO_RPC_URL",
            42_220,
            _forkBlock("CELO", CELO_PINNED_BLOCK),
            0,
            OP_ACCOUNT,
            false,
            CELO_POOL_MANAGER
        );
        _openLeg(c);
        address[] memory aggregatorHooks = new address[](3);
        aggregatorHooks[0] = 0xd19Bee78f906b4Eb56504cf70d95b0B7B1Cf2888;
        aggregatorHooks[1] = 0x12884E158F4E3A2c539B1d845126D72faF7B2888;
        aggregatorHooks[2] = 0x9e9B8D50a7b39B94F6A1F5729509638589122888;
        address laterAggregatorHook = 0xc527e1F066c93F431542b7eefcC4E76A436e2888;
        _checkPolicy(aggregatorHooks, false);
        assertEq(IL2V4FeePolicy(V4_FEE_POLICY).rulesets(laterAggregatorHook), address(0), "later hook assignment");

        address usdc = 0xcebA9300f2b948710d2653dD7B07f33A8B32118C;
        address usdt = 0x48065fbBE25f71C9282ddf5e1cD6D6A887483D5e;
        address token0dc4 = 0x0DC4F92879B7670e5f4e4e6e3c801D229129D90D;
        IL2PoolManager.PoolKey[] memory keys = new IL2PoolManager.PoolKey[](6);
        keys[0] = _key(usdc, 0xD76f5Faf6888e24D9F04Bf92a0c8B921FE4390e0, 1000, 10, address(0));
        keys[1] = _key(token0dc4, usdc, 3000, 30, address(0));
        keys[2] = _key(usdt, 0x8A567e2aE79CA692Bd748aB832081C45de4041eA, 100, 1, address(0));
        keys[3] = _key(usdt, usdc, DYNAMIC_FEE, 1, aggregatorHooks[1]);
        keys[4] = _key(token0dc4, usdt, DYNAMIC_FEE, 1, aggregatorHooks[0]);
        keys[5] = _key(usdt, usdc, DYNAMIC_FEE, 1, laterAggregatorHook);
        _deliverAndCheck(c, keys);

        assertEq(IL2AggregatorHook(aggregatorHooks[1]).pollTokenJar(), proposalTokenJars[CELO_L1_MESSENGER]);
        console2.log("assigned aggregator hook now resolves the TokenJar from the adapter");
        _swapAndCollect(c.name, c.poolManager, keys[0], true, 10e6);
    }

    function _soneium() internal {
        OpChain memory c = OpChain(
            "Soneium",
            "SONEIUM_RPC_URL",
            1868,
            _forkBlock("SONEIUM", SONEIUM_PINNED_BLOCK),
            1,
            OP_ACCOUNT,
            false,
            SONEIUM_XLAYER_POOL_MANAGER
        );
        _openLeg(c);
        _checkPolicy(new address[](0), false);
        address laterAggregatorHook = 0x27a4A1d232b5F328C423Aa536807686226D4A888;
        assertEq(IL2V4FeePolicy(V4_FEE_POLICY).rulesets(laterAggregatorHook), address(0), "later hook assignment");

        address token3f99 = 0x3f99231dD03a9F0E7e3421c92B7b90fbe012985a;
        address tokenBa99 = 0xbA9986D2381edf1DA03B0B9c1f8b00dc4AacC369;
        IL2PoolManager.PoolKey[] memory keys = new IL2PoolManager.PoolKey[](5);
        keys[0] = _key(address(0), token3f99, 3000, 60, address(0));
        keys[1] = _key(address(0), tokenBa99, 3000, 60, address(0));
        keys[2] = _key(0x3A337a6adA9d885b6Ad95ec48F9b75f197b5AE35, tokenBa99, 50, 1, address(0));
        keys[3] = _key(token3f99, tokenBa99, 0, 1, 0xf023529cB21581D8460539781849b756f4698800);
        keys[4] = _key(token3f99, tokenBa99, DYNAMIC_FEE, 1, laterAggregatorHook);
        _deliverAndCheck(c, keys);

        _swapAndCollect(c.name, c.poolManager, keys[1], false, 10e6);
    }

    function _xLayer() internal {
        OpChain memory c = OpChain(
            "X Layer",
            "XLAYER_RPC_URL",
            196,
            _forkBlock("XLAYER", XLAYER_PINNED_BLOCK),
            2,
            OP_ACCOUNT,
            false,
            SONEIUM_XLAYER_POOL_MANAGER
        );
        _openLeg(c);
        address[] memory aggregatorHooks = new address[](4);
        aggregatorHooks[0] = 0xafd4bdbd109918ace3BfF2Ef36dceD519e742888;
        aggregatorHooks[1] = 0x879291C8FC2c8eC6852E0c6F8da887A18e932888;
        aggregatorHooks[2] = 0x2b6c895d326b0e1b48C09cc3a32a91B976DC2888;
        aggregatorHooks[3] = 0xA5d013c9412654F0926845DBce22D85Ca25E2888;
        _checkPolicy(aggregatorHooks, true);
        address[4] memory launcherHooks = [
            0xde758D7B3202b7f4f842E8313Fc04Bf19c6Be000,
            0xcaf0443A5F171DC1dd5574eE50dD2c45274da000,
            0x95bcb80e3804a085d23778F2956c305d6488e000,
            0x58DF162fF41e5cB42B8515f75F90C1841938A000
        ];
        for (uint256 i; i < 4; ++i) {
            assertEq(IL2V4FeePolicy(V4_FEE_POLICY).rulesets(launcherHooks[i]), HOOKLESS_RULESET, "launcher hook");
        }

        address usdt0 = 0x779Ded0c9e1022225f8E0630b35a9b54bE713736;
        IL2PoolManager.PoolKey[] memory keys = new IL2PoolManager.PoolKey[](6);
        keys[0] = _key(address(0), usdt0, 66, 1, address(0));
        keys[1] = _key(usdt0, 0xB6CEceAB302E2E4948951eE7843FC24E92933061, 48, 1, address(0));
        keys[2] = _key(usdt0, 0x9b0189B80C7041c98cE354531e039b8f0fa7258D, 5000, 50, address(0));
        keys[3] = _key(0x4ae46a509F6b1D9056937BA4500cb143933D2dc8, usdt0, DYNAMIC_FEE, 1, ARB_XLAYER_STABLE_PAIR_HOOK);
        keys[4] = _key(address(0), usdt0, DYNAMIC_FEE, 60, 0xc54aC33a60BeED0c10C32D8E4434166AF68550cc);
        keys[5] = _key(
            usdt0, 0xe538905cf8410324e03A5A23C1c177a474D59b2b, 3000, 60, 0x461332830E361576D7E0A9F2675FD202Ee49C040
        );
        _deliverAndCheck(c, keys);

        _swapAndCollect(c.name, c.poolManager, keys[0], false, 10e6);
    }

    function _worldChain() internal {
        OpChain memory c = OpChain(
            "World Chain",
            "WORLDCHAIN_RPC_URL",
            480,
            _forkBlock("WORLDCHAIN", WORLDCHAIN_PINNED_BLOCK),
            3,
            WORLD_ACCOUNT,
            true,
            WORLD_POOL_MANAGER
        );
        _openLeg(c);
        _checkPolicy(new address[](0), false);

        address wld = 0x2cFc85d8E48F8EAB294be644d9E25C3030863003;
        address usdc = 0x79A02482A880bCE3F13e09Da970dC34db4CD24d1;
        IL2PoolManager.PoolKey[] memory keys = new IL2PoolManager.PoolKey[](4);
        keys[0] = _key(address(0), wld, 3000, 60, address(0));
        keys[1] = _key(wld, 0x5a6D5bC18cb00A0FAA63F5987914090434c6f648, 10_000, 200, address(0));
        keys[2] = _key(0x4200000000000000000000000000000000000006, usdc, 500, 10, address(0));
        keys[3] = _key(0x0DC4F92879B7670e5f4e4e6e3c801D229129D90D, usdc, 3000, 60, address(0));
        _deliverAndCheck(c, keys);

        _swapAndCollect(c.name, c.poolManager, keys[2], true, 0.01 ether);
    }

    function _zora() internal {
        OpChain memory c = OpChain(
            "Zora",
            "ZORA_RPC_URL",
            7_777_777,
            _forkBlock("ZORA", ZORA_PINNED_BLOCK),
            4,
            ZORA_ACCOUNT,
            true,
            ZORA_POOL_MANAGER
        );
        _openLeg(c);
        _checkPolicy(new address[](0), false);

        address usdzc = 0xCccCCccc7021b32EBb4e8C08314bD62F7c653EC4;
        IL2PoolManager.PoolKey[] memory keys = new IL2PoolManager.PoolKey[](3);
        keys[0] = _key(address(0), usdzc, 500, 10, address(0));
        keys[1] = _key(0x4200000000000000000000000000000000000006, usdzc, 500, 10, address(0));
        keys[2] = _key(address(0), usdzc, 3000, 60, address(0));
        _deliverAndCheck(c, keys);

        _swapAndCollect(c.name, c.poolManager, keys[1], true, 0.01 ether);
    }

    function _openLeg(OpChain memory c) internal {
        vm.createSelectFork(vm.envString(c.rpcEnv), c.forkBlock);
        console2.log("");
        console2.log(string.concat("== ", c.name, " fork block"), block.number);
        assertEq(block.chainid, c.chainId, "wrong chain");
        OpAction memory action = opActions[c.actionIndex];
        assertEq(action.account, c.account, "leg account");
        assertEq(action.poolManager, c.poolManager, "leg PoolManager");
        assertEq(IL2CrossDomainMessenger(L2_MESSENGER).otherMessenger(), action.l1Messenger, "L1 messenger mismatch");

        assertGt(c.account.code.length, 0, "CrossChainAccount has no code");
        (address accountMessenger, address accountOwner) = _accountConfig(c.account, c.legacyAccount);
        assertEq(accountMessenger, L2_MESSENGER, "CrossChainAccount messenger");
        assertEq(accountOwner, TIMELOCK, "CrossChainAccount L1 owner");

        assertGt(c.poolManager.code.length, 0, "PoolManager has no code");
        assertEq(IL2PoolManager(c.poolManager).owner(), c.account, "PoolManager owner is not the CrossChainAccount");
        assertEq(IPoolManager(c.poolManager).protocolFeeController(), address(0), "controller already set");
        console2.log("PoolManager owner (CrossChainAccount)", c.account);
        console2.log("protocolFeeController before", IPoolManager(c.poolManager).protocolFeeController());
        _checkAdapter(c, proposalTokenJars[action.l1Messenger]);
    }

    function _checkAdapter(OpChain memory c, address jar) internal view {
        IL2V4FeeAdapter adapter = IL2V4FeeAdapter(V4_FEE_ADAPTER);
        assertGt(V4_FEE_ADAPTER.code.length, 0, "adapter has no code");
        assertEq(adapter.owner(), c.account, "adapter owner");
        assertEq(adapter.POOL_MANAGER(), c.poolManager, "adapter PoolManager");
        assertEq(adapter.TOKEN_JAR(), jar, "adapter TokenJar is not the proposal 95 TokenJar");
        assertEq(adapter.policy(), V4_FEE_POLICY, "adapter policy");
        assertEq(adapter.feeSetter(), c.account, "adapter fee setter");
        assertGt(jar.code.length, 0, "TokenJar has no code");
        assertEq(ITokenJar(payable(jar)).owner(), c.account, "TokenJar owner");
        console2.log("adapter TOKEN_JAR (same as proposal 95)", jar);
        console2.log("TokenJar releaser", ITokenJar(payable(jar)).releaser());
    }

    function _checkPolicy(address[] memory aggregatorHooks, bool hasStablePairHook) internal view {
        IL2V4FeePolicy policy = IL2V4FeePolicy(V4_FEE_POLICY);
        address account = IL2V4FeeAdapter(V4_FEE_ADAPTER).owner();
        assertGt(V4_FEE_POLICY.code.length, 0, "policy has no code");
        assertEq(policy.owner(), account, "policy owner");
        assertEq(policy.feeSetter(), account, "policy fee setter");
        assertEq(policy.defaultFee(), 0, "global default fee");
        assertEq(policy.rulesets(address(0)), HOOKLESS_RULESET, "hookless ruleset");
        assertEq(policy.rulesets(NATIVE_MATH_KEY), address(0), "hooked static-fee ruleset must be unset");
        assertEq(policy.rulesets(AGGREGATOR_KEY), AGGREGATOR_RULESET, "aggregator ruleset key");
        _checkHooklessCurve();

        IL2AggregatorRuleset aggregator = IL2AggregatorRuleset(AGGREGATOR_RULESET);
        assertEq(aggregator.owner(), account, "aggregator ruleset owner");
        assertEq(aggregator.VOLATILE_PAIR_FEE(), VOLATILE_PAIR_FEE, "aggregator volatile fee");
        assertEq(aggregator.STABLE_PAIR_FEE(), STABLE_PAIR_FEE, "aggregator stable fee");
        for (uint256 i; i < aggregatorHooks.length; ++i) {
            assertEq(policy.rulesets(aggregatorHooks[i]), AGGREGATOR_RULESET, "aggregator hook assignment");
            assertGt(IL2AggregatorHook(aggregatorHooks[i]).protocolFeeMultiplier(), 0, "aggregator multiplier");
        }

        assertGt(STABLE_PAIR_RULESET.code.length, 0, "StablePair ruleset missing");
        assertGt(VOLATILE_PAIR_RULESET.code.length, 0, "VolatilePair ruleset missing");
        if (hasStablePairHook) {
            assertEq(policy.rulesets(ARB_XLAYER_STABLE_PAIR_HOOK), STABLE_PAIR_RULESET, "StablePair assignment");
        } else {
            assertEq(ARB_XLAYER_STABLE_PAIR_HOOK.code.length, 0, "unassigned StablePair hook");
        }
        address[4] memory otherPairHooks =
            [ETH_STABLE_PAIR_HOOK, ETH_VOLATILE_PAIR_HOOK, RH_STABLE_PAIR_HOOK, RH_VOLATILE_PAIR_HOOK];
        for (uint256 i; i < 4; ++i) {
            assertEq(otherPairHooks[i].code.length, 0, "unassigned pair hook");
        }
        console2.log("policy matches the proposal 104 setup; assigned aggregator hooks:", aggregatorHooks.length);
    }

    function _checkHooklessCurve() internal view {
        (uint24[8] memory floors, uint24[8] memory alphas, uint32[8] memory betas) = _buckets();
        IL2StaticCurveRuleset curve = IL2StaticCurveRuleset(HOOKLESS_RULESET);
        assertEq(curve.feeBucketsLength(), 8, "bucket count");
        for (uint256 i; i < 8; ++i) {
            (uint24 floor, uint24 alpha, uint32 beta) = curve.feeBucket(i);
            assertEq(floor, floors[i], "bucket floor");
            assertEq(alpha, alphas[i], "bucket alpha");
            assertEq(beta, betas[i], "bucket beta");
        }
    }

    function _deliverAndCheck(OpChain memory c, IL2PoolManager.PoolKey[] memory keys) internal {
        for (uint256 i; i < keys.length; ++i) {
            (uint160 sqrtPrice, uint24 protocolFee) = _slot0(c.poolManager, keys[i]);
            assertGt(sqrtPrice, 0, "test pool is not initialized");
            assertEq(protocolFee, 0, "pool already has a protocol fee");
            assertEq(IL2V4FeeAdapter(V4_FEE_ADAPTER).poolOverrides(_poolId(keys[i])), 0, "pool override");
        }
        (bool pushedEarly,) = V4_FEE_ADAPTER.call(abi.encodeCall(IL2V4FeeAdapter.triggerFeeUpdate, (keys[0])));
        assertFalse(pushedEarly, "fee push must fail before the adapter is the controller");

        Deposit memory dep = deposits[opActions[c.actionIndex].l1Messenger];
        _checkRelayCalldata(c, dep.data);
        uint256 relayGas = _relay(c, dep);
        console2.log("deposit gas limit", uint256(dep.gasLimit));
        console2.log("relay gas used (with intrinsic gas)", relayGas);
        console2.log("forward gas used, budget is minGasLimit 200000", _measureForward(c));

        assertEq(IPoolManager(c.poolManager).protocolFeeController(), V4_FEE_ADAPTER, "controller not set");
        assertEq(IL2PoolManager(c.poolManager).owner(), c.account, "PoolManager owner changed");
        _checkAdapter(c, proposalTokenJars[opActions[c.actionIndex].l1Messenger]);
        console2.log("protocolFeeController after", IPoolManager(c.poolManager).protocolFeeController());

        for (uint256 i; i < keys.length; ++i) {
            (, uint24 untouched) = _slot0(c.poolManager, keys[i]);
            assertEq(untouched, 0, "delivery must not set pool fees by itself");
        }
        vm.prank(address(0xBEEF));
        IL2V4FeeAdapter(V4_FEE_ADAPTER).batchTriggerFeeUpdate(keys);
        for (uint256 i; i < keys.length; ++i) {
            _checkPushedFee(c.poolManager, keys[i]);
        }
    }

    function _checkRelayCalldata(OpChain memory c, bytes memory data) internal view {
        OpAction memory action = opActions[c.actionIndex];
        (bytes4 selector, bytes memory args) = _split(data);
        assertEq(selector, IL2CrossDomainMessenger.relayMessage.selector, "deposit is not relayMessage");
        (uint256 nonce, address sender, address target, uint256 value, uint256 minGasLimit, bytes memory message) =
            abi.decode(args, (uint256, address, address, uint256, uint256, bytes));
        assertEq(nonce >> 240, 1, "message version");
        assertEq(sender, TIMELOCK, "relay sender");
        assertEq(target, c.account, "relay target");
        assertEq(value, 0, "relay value");
        assertEq(minGasLimit, action.minGasLimit, "relay minGasLimit");
        assertEq(message, action.message, "relay message differs from the on-chain proposal bytes");
        assertFalse(IL2CrossDomainMessenger(L2_MESSENGER).successfulMessages(keccak256(data)), "already relayed");
    }

    function _relay(OpChain memory c, Deposit memory dep) internal returns (uint256 gasUsed) {
        uint256 intrinsic = _intrinsicGas(dep.data);
        _cool(c);
        vm.recordLogs();
        vm.prank(dep.from);
        uint256 before = gasleft();
        (bool ok,) = L2_MESSENGER.call{ gas: dep.gasLimit - intrinsic }(dep.data);
        gasUsed = before - gasleft() + intrinsic;
        assertTrue(ok, "relayMessage reverted");

        bytes32 msgHash = keccak256(dep.data);
        assertTrue(IL2CrossDomainMessenger(L2_MESSENGER).successfulMessages(msgHash), "message not successful");
        assertFalse(IL2CrossDomainMessenger(L2_MESSENGER).failedMessages(msgHash), "message marked failed");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 relayed;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == L2_MESSENGER && _hasTopic(logs[i], RELAYED_MESSAGE)) {
                assertEq(logs[i].topics[1], msgHash, "RelayedMessage hash");
                ++relayed;
            }
        }
        assertEq(relayed, 1, "RelayedMessage event missing");
        assertLe(gasUsed, dep.gasLimit, "relay used more gas than the deposit gas limit");
    }

    function _measureForward(OpChain memory c) internal returns (uint256 gasUsed) {
        uint256 snapshot = vm.snapshotState();
        vm.prank(c.account);
        IPoolManager(c.poolManager).setProtocolFeeController(address(0));
        _cool(c);
        vm.mockCall(
            L2_MESSENGER, abi.encodeCall(IL2CrossDomainMessenger.xDomainMessageSender, ()), abi.encode(TIMELOCK)
        );
        bytes memory forwardCall = opActions[c.actionIndex].message;
        vm.prank(L2_MESSENGER);
        uint256 before = gasleft();
        (bool ok,) = c.account.call{ gas: OP_MIN_GAS_LIMIT }(forwardCall);
        gasUsed = before - gasleft();
        assertTrue(ok, "forward reverted with minGasLimit gas");
        assertEq(IPoolManager(c.poolManager).protocolFeeController(), V4_FEE_ADAPTER, "forward did not set controller");

        vm.mockCall(
            L2_MESSENGER, abi.encodeCall(IL2CrossDomainMessenger.xDomainMessageSender, ()), abi.encode(address(0xBAD))
        );
        vm.prank(L2_MESSENGER);
        (bool spoofed,) = c.account.call(forwardCall);
        assertFalse(spoofed, "CrossChainAccount accepted an L1 sender other than the Timelock");
        vm.prank(address(0xBAD));
        (bool direct,) = c.account.call(forwardCall);
        assertFalse(direct, "CrossChainAccount accepted a caller other than the messenger");
        vm.clearMockedCalls();
        vm.revertToState(snapshot);
    }

    function _cool(OpChain memory c) internal {
        vm.cool(L2_MESSENGER);
        vm.cool(address(uint160(uint256(vm.load(L2_MESSENGER, IMPLEMENTATION_SLOT)))));
        vm.cool(c.account);
        vm.cool(c.poolManager);
    }

    function _checkPushedFee(address poolManager, IL2PoolManager.PoolKey memory key) internal view {
        (, uint24 protocolFee) = _slot0(poolManager, key);
        uint24 adapterFee = IL2V4FeeAdapter(V4_FEE_ADAPTER).getFee(key);
        assertEq(protocolFee, adapterFee, "PoolManager fee differs from adapter fee");
        assertEq(adapterFee, IL2V4FeePolicy(V4_FEE_POLICY).computeFee(key), "adapter fee differs from policy fee");
        assertEq(protocolFee, _expectedFee(key), "pushed fee differs from the stated configuration");
        console2.log("pool lpFee / tickSpacing / hooks:", uint256(key.fee), uint256(int256(key.tickSpacing)), key.hooks);
        console2.log("  protocol fee per direction (pips)", uint256(protocolFee & 0xfff));
    }

    function _expectedFee(IL2PoolManager.PoolKey memory key) internal view returns (uint24) {
        if (key.hooks == address(0)) return _curve(key.fee);
        address ruleset = IL2V4FeePolicy(V4_FEE_POLICY).rulesets(key.hooks);
        if (ruleset == AGGREGATOR_RULESET) {
            bool stable = IL2AggregatorRuleset(AGGREGATOR_RULESET).isStablePair(key.currency0, key.currency1);
            uint24 perDirection =
                (stable ? STABLE_PAIR_FEE : VOLATILE_PAIR_FEE) / IL2AggregatorHook(key.hooks).protocolFeeMultiplier();
            return (perDirection << 12) | perDirection;
        }
        if (ruleset == STABLE_PAIR_RULESET) {
            (, uint24 optimalFeeE6,,) = IL2StablePairHook(key.hooks).feeConfig(_poolId(key));
            return _curve(optimalFeeE6);
        }
        assertEq(ruleset, address(0), "unexpected ruleset in a test pool");
        return 0;
    }

    function _buckets()
        internal
        pure
        returns (uint24[8] memory floors, uint24[8] memory alphas, uint32[8] memory betas)
    {
        floors = [uint24(0), 3, 75, 100, 375, 500, 2500, 5500];
        alphas = [uint24(1), 1, 20, 25, 100, 125, 400, 1000];
        betas = [uint32(0), 263_889, 200_000, 272_728, 200_000, 137_500, 200_000, 0];
    }

    function _curve(uint24 lpFee) internal pure returns (uint24) {
        (uint24[8] memory floors, uint24[8] memory alphas, uint32[8] memory betas) = _buckets();
        uint256 b;
        for (uint256 i = 7; i > 0; --i) {
            if (floors[i] <= lpFee) {
                b = i;
                break;
            }
        }
        uint256 perDirection = uint256(alphas[b]) + uint256(betas[b]) * (lpFee - floors[b]) / 1_000_000;
        if (perDirection > 1000) perDirection = 1000;
        return uint24((perDirection << 12) | perDirection);
    }

    function _swapAndCollect(
        string memory name,
        address poolManager,
        IL2PoolManager.PoolKey memory key,
        bool zeroForOne,
        uint256 amountIn
    )
        internal
    {
        IL2PoolManager manager = IL2PoolManager(poolManager);
        address input = zeroForOne ? key.currency0 : key.currency1;
        assertTrue(input != address(0), "swap input must be an ERC20");
        (, uint24 protocolFee) = _slot0(poolManager, key);
        uint256 ceiling = amountIn * (zeroForOne ? protocolFee & 0xfff : protocolFee >> 12) / 1_000_000;
        assertGt(ceiling, 0, "swap pool has no protocol fee");
        assertEq(manager.protocolFeesAccrued(input), 0, "fees already accrued");

        deal(input, SWAPPER, amountIn);
        manager.unlock(abi.encode(key, zeroForOne, amountIn));
        uint256 accrued = manager.protocolFeesAccrued(input);
        assertGt(accrued, 0, "swap accrued no protocol fee");
        assertLe(accrued, ceiling, "accrued above the protocol fee rate");
        assertGe(accrued, ceiling * 9 / 10, "accrued far below the protocol fee rate");
        _collect(input, accrued);
        console2.log(string.concat(name, ": swap input currency"), input);
        console2.log("  amount in / protocol fee collected to the TokenJar", amountIn, accrued);
    }

    /// @dev PoolManager callback for the exact-input swap started in _swapAndCollect. SWAPPER pays and receives.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (IL2PoolManager.PoolKey memory key, bool zeroForOne, uint256 amountIn) =
            abi.decode(data, (IL2PoolManager.PoolKey, bool, uint256));
        IL2PoolManager manager = IL2PoolManager(msg.sender);
        assertEq(msg.sender, IL2V4FeeAdapter(V4_FEE_ADAPTER).POOL_MANAGER(), "callback is not from the PoolManager");
        int256 delta = manager.swap(
            key,
            IL2PoolManager.SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? MIN_SQRT_PRICE + 1 : MAX_SQRT_PRICE - 1
            }),
            ""
        );
        (int128 inputDelta, int128 outputDelta) =
            zeroForOne ? (int128(delta >> 128), int128(delta)) : (int128(delta), int128(delta >> 128));
        assertEq(uint256(uint128(-inputDelta)), amountIn, "swap did not consume the full input");
        address input = zeroForOne ? key.currency0 : key.currency1;
        manager.sync(input);
        vm.prank(SWAPPER);
        assertTrue(IL2ERC20(input).transfer(msg.sender, amountIn), "input transfer");
        manager.settle();
        manager.take(zeroForOne ? key.currency1 : key.currency0, SWAPPER, uint256(uint128(outputDelta)));
        return "";
    }

    function _collect(address currency, uint256 accrued) internal {
        address jar = IL2V4FeeAdapter(V4_FEE_ADAPTER).TOKEN_JAR();
        address poolManager = IL2V4FeeAdapter(V4_FEE_ADAPTER).POOL_MANAGER();
        uint256 jarBefore = _balance(currency, jar);
        IL2V4FeeAdapter.CollectParams[] memory params = new IL2V4FeeAdapter.CollectParams[](1);
        params[0] = IL2V4FeeAdapter.CollectParams({ currency: currency, amount: 0 });
        vm.prank(address(0xC0FFEE));
        IL2V4FeeAdapter(V4_FEE_ADAPTER).collect(params);
        assertEq(_balance(currency, jar) - jarBefore, accrued, "TokenJar did not receive the accrued fee");
        assertEq(IL2PoolManager(poolManager).protocolFeesAccrued(currency), 0, "accrued fees not cleared");
    }

    // Arbitrum retryable: StablePair hook fee configuration.

    function _arbitrum() internal {
        arbitrumForkBlock = _forkBlock("ARBITRUM", ARBITRUM_PINNED_BLOCK);
        vm.createSelectFork(vm.envString("ARBITRUM_RPC_URL"), arbitrumForkBlock);
        console2.log("");
        console2.log("== Arbitrum fork block (L2)", arbitrumForkBlock);
        assertEq(block.chainid, 42_161, "wrong chain");

        address hook = address(STABLE_PAIR_HOOK);
        assertGt(hook.code.length, 0, "hook has no code");
        assertEq(address(uint160(uint256(vm.load(hook, IMPLEMENTATION_SLOT)))), STABLE_PAIR_HOOK_IMPLEMENTATION, "impl");
        assertTrue(
            STABLE_PAIR_HOOK.hasRole(CONFIG_MANAGER_ROLE, ALIASED_TIMELOCK), "aliased Timelock lacks config role"
        );
        assertTrue(STABLE_PAIR_HOOK.hasRole(bytes32(0), ALIASED_TIMELOCK), "aliased Timelock lacks admin role");

        (bytes32[] memory poolIds, IL2StablePairHook.StableFeeConfig[] memory configs) = _decodeTicketData();
        IL2StablePairHook.StableFeeConfig[] memory before = _arbitrumPreState(poolIds, configs);
        (uint24 ts1FeeBefore, uint24 ts2FeeBefore) = _stablePairPolicyFees();

        uint256 gasUsed = _deliverTicket(hook);
        console2.log("ticket gas used (with intrinsic gas)", gasUsed);
        console2.log("ticket gas limit", ticket.gasLimit);
        assertLt(gasUsed, ticket.gasLimit, "ticket gas limit too low");

        _arbitrumPostState(poolIds, before);
        (uint24 ts1FeeAfter, uint24 ts2FeeAfter) = _stablePairPolicyFees();
        assertEq(ts1FeeAfter, _curve(7), "TS1 protocol fee under the proposal 104 policy");
        assertEq(ts2FeeAfter, _curve(7), "TS2 protocol fee under the proposal 104 policy");
        console2.log(
            "proposal 104 policy fee per direction (pips), TS1 before/after:",
            uint256(ts1FeeBefore & 0xfff),
            uint256(ts1FeeAfter & 0xfff)
        );
        console2.log(
            "proposal 104 policy fee per direction (pips), TS2 before/after:",
            uint256(ts2FeeBefore & 0xfff),
            uint256(ts2FeeAfter & 0xfff)
        );

        console2.log("Arbitrum basefee (wei)", block.basefee);
        console2.log("ticket maxFeePerGas (wei)", ticket.maxFeePerGas);
        assertGe(ticket.maxFeePerGas, block.basefee, "auto-redeem would fail at the current Arbitrum basefee");
    }

    function _decodeTicketData()
        internal
        view
        returns (bytes32[] memory poolIds, IL2StablePairHook.StableFeeConfig[] memory configs)
    {
        (bytes4 selector, bytes memory args) = _split(ticket.data);
        assertEq(selector, IL2StablePairHook.batchUpdateFeeConfig.selector, "ticket data is not batchUpdateFeeConfig");
        (poolIds, configs) = abi.decode(args, (bytes32[], IL2StablePairHook.StableFeeConfig[]));
        assertEq(ticket.data, abi.encodeCall(IL2StablePairHook.batchUpdateFeeConfig, (poolIds, configs)), "encoding");
        assertEq(poolIds.length, 2, "pool count");
        assertEq(configs.length, 2, "config count");
        assertEq(poolIds[0], POOL_ID_TS1, "first pool");
        assertEq(poolIds[1], POOL_ID_TS2, "second pool");
        address hook = address(STABLE_PAIR_HOOK);
        assertEq(_poolId(_key(ARBITRUM_USDG, ARBITRUM_USDC, DYNAMIC_FEE, 1, hook)), POOL_ID_TS1, "TS1 pool key");
        assertEq(_poolId(_key(ARBITRUM_USDG, ARBITRUM_USDC, DYNAMIC_FEE, 2, hook)), POOL_ID_TS2, "TS2 pool key");
    }

    function _arbitrumPreState(
        bytes32[] memory poolIds,
        IL2StablePairHook.StableFeeConfig[] memory configs
    )
        internal
        view
        returns (IL2StablePairHook.StableFeeConfig[] memory before)
    {
        before = new IL2StablePairHook.StableFeeConfig[](2);
        for (uint256 i; i < 2; ++i) {
            before[i] = _feeConfig(poolIds[i]);
            console2.log("pool", vm.toString(poolIds[i]));
            console2.log(
                "  optimalFeeE6 before / k / targetMultiplier",
                uint256(before[i].optimalFeeE6),
                uint256(before[i].k),
                uint256(before[i].targetMultiplier)
            );
            assertEq(configs[i].k, before[i].k, "ticket changes k");
            assertEq(configs[i].targetMultiplier, before[i].targetMultiplier, "ticket changes targetMultiplier");
            assertEq(configs[i].referenceSqrtPriceX96, before[i].referenceSqrtPriceX96, "ticket changes reference");
            assertEq(configs[i].optimalFeeE6, 7, "ticket optimalFeeE6");
        }
        assertEq(before[0].optimalFeeE6, 50, "TS1 starts at 0.5 bps");
        assertEq(before[1].optimalFeeE6, 8, "TS2 starts at 0.08 bps");

        IL2V4FeePolicy policy = IL2V4FeePolicy(V4_FEE_POLICY);
        assertEq(policy.rulesets(address(STABLE_PAIR_HOOK)), STABLE_PAIR_RULESET, "104 policy StablePair ruleset");
        assertEq(policy.owner(), ALIASED_TIMELOCK, "Arbitrum policy owner");
        assertEq(policy.feeSetter(), ALIASED_TIMELOCK, "Arbitrum policy fee setter");
        assertEq(policy.rulesets(address(0)), HOOKLESS_RULESET, "Arbitrum hookless ruleset");
        assertEq(policy.rulesets(AGGREGATOR_KEY), AGGREGATOR_RULESET, "Arbitrum aggregator key");
        assertEq(policy.rulesets(NATIVE_MATH_KEY), address(0), "Arbitrum hooked static-fee ruleset");
        assertEq(policy.defaultFee(), 0, "Arbitrum default fee");
        _checkHooklessCurve();
    }

    function _arbitrumPostState(
        bytes32[] memory poolIds,
        IL2StablePairHook.StableFeeConfig[] memory before
    )
        internal
        view
    {
        for (uint256 i; i < 2; ++i) {
            IL2StablePairHook.StableFeeConfig memory updated = _feeConfig(poolIds[i]);
            assertEq(updated.optimalFeeE6, 7, "optimalFeeE6 not updated");
            assertEq(updated.k, before[i].k, "k changed");
            assertEq(updated.targetMultiplier, before[i].targetMultiplier, "targetMultiplier changed");
            assertEq(updated.referenceSqrtPriceX96, before[i].referenceSqrtPriceX96, "reference price changed");
            (uint40 decaying, uint160 cachedPrice, uint40 stateBlock) = STABLE_PAIR_HOOK.feeState(poolIds[i]);
            assertEq(decaying, UNDEFINED_DECAYING_FEE_E12, "fee state not reset");
            assertEq(cachedPrice, 0, "cached price not reset");
            assertEq(stateBlock, arbitrumForkBlock, "fee state block");
            console2.log("  optimalFeeE6 after", uint256(updated.optimalFeeE6));
        }
        address hook = address(STABLE_PAIR_HOOK);
        assertEq(address(uint160(uint256(vm.load(hook, IMPLEMENTATION_SLOT)))), STABLE_PAIR_HOOK_IMPLEMENTATION, "impl");
        assertTrue(STABLE_PAIR_HOOK.hasRole(CONFIG_MANAGER_ROLE, ALIASED_TIMELOCK), "config role changed");
        assertTrue(STABLE_PAIR_HOOK.hasRole(bytes32(0), ALIASED_TIMELOCK), "admin role changed");
    }

    function _stablePairPolicyFees() internal view returns (uint24 ts1Fee, uint24 ts2Fee) {
        address hook = address(STABLE_PAIR_HOOK);
        ts1Fee = IL2V4FeePolicy(V4_FEE_POLICY).computeFee(_key(ARBITRUM_USDG, ARBITRUM_USDC, DYNAMIC_FEE, 1, hook));
        ts2Fee = IL2V4FeePolicy(V4_FEE_POLICY).computeFee(_key(ARBITRUM_USDG, ARBITRUM_USDC, DYNAMIC_FEE, 2, hook));
    }

    function _deliverTicket(address hook) internal returns (uint256 gasUsed) {
        // The fork cannot run the ArbSys precompile, and block.number is the L1 block on an Arbitrum fork, so
        // arbBlockNumber() answers with the pinned L2 block, as ArbSys does on Arbitrum.
        vm.mockCall(address(100), abi.encodeWithSelector(bytes4(0xa3b1b31d)), abi.encode(arbitrumForkBlock));
        uint256 intrinsic = _intrinsicGas(ticket.data);
        vm.cool(hook);
        vm.cool(STABLE_PAIR_HOOK_IMPLEMENTATION);
        vm.recordLogs();
        vm.prank(ticketL2Sender);
        uint256 before = gasleft();
        (bool ok,) = hook.call{ gas: ticket.gasLimit - intrinsic }(ticket.data);
        gasUsed = before - gasleft() + intrinsic;
        assertTrue(ok, "StablePair update reverted with the ticket gas limit");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 updates;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == hook && _hasTopic(logs[i], FEE_CONFIG_UPDATED)) ++updates;
        }
        assertEq(updates, 2, "expected two FeeConfigUpdated events");
    }

    // Helpers.

    function _forkBlock(string memory chain, uint256 pinned) internal view returns (uint256) {
        return vm.envOr(string.concat(chain, "_FORK_BLOCK"), pinned);
    }

    function _l1Messengers() internal pure returns (address[5] memory) {
        return [CELO_L1_MESSENGER, SONEIUM_L1_MESSENGER, XLAYER_L1_MESSENGER, WORLD_L1_MESSENGER, ZORA_L1_MESSENGER];
    }

    function _accountConfig(address account, bool legacy) internal view returns (address messenger, address owner) {
        if (legacy) {
            messenger = address(uint160(uint256(vm.load(account, bytes32(0)))));
            owner = address(uint160(uint256(vm.load(account, bytes32(uint256(1))))));
        } else {
            messenger = IL2CrossChainAccount(account).messenger();
            owner = IL2CrossChainAccount(account).l1Owner();
        }
    }

    function _feeConfig(bytes32 poolId) internal view returns (IL2StablePairHook.StableFeeConfig memory config) {
        (config.k, config.optimalFeeE6, config.targetMultiplier, config.referenceSqrtPriceX96) =
            STABLE_PAIR_HOOK.feeConfig(poolId);
    }

    function _slot0(
        address poolManager,
        IL2PoolManager.PoolKey memory key
    )
        internal
        view
        returns (uint160 sqrtPriceX96, uint24 protocolFee)
    {
        uint256 data = uint256(IL2PoolManager(poolManager).extsload(keccak256(abi.encode(_poolId(key), POOLS_SLOT))));
        sqrtPriceX96 = uint160(data);
        protocolFee = uint24(data >> 184);
    }

    function _key(
        address currency0,
        address currency1,
        uint24 fee,
        int24 tickSpacing,
        address hooks
    )
        internal
        pure
        returns (IL2PoolManager.PoolKey memory)
    {
        return IL2PoolManager.PoolKey(currency0, currency1, fee, tickSpacing, hooks);
    }

    function _poolId(IL2PoolManager.PoolKey memory key) internal pure returns (bytes32) {
        return keccak256(abi.encode(key));
    }

    function _balance(address currency, address account) internal view returns (uint256) {
        return currency == address(0) ? account.balance : IL2ERC20(currency).balanceOf(account);
    }

    function _hasTopic(Vm.Log memory log, bytes32 topic) internal pure returns (bool) {
        return log.topics.length > 0 && log.topics[0] == topic;
    }

    function _intrinsicGas(bytes memory data) internal pure returns (uint256 gas) {
        gas = 21_000;
        for (uint256 i; i < data.length; ++i) {
            gas += data[i] == 0 ? 4 : 16;
        }
    }

    function _alias(address l1Address) internal pure returns (address) {
        unchecked {
            return address(uint160(l1Address) + ALIAS_OFFSET);
        }
    }

    function _split(bytes memory data) internal pure returns (bytes4 selector, bytes memory args) {
        require(data.length >= 4, "calldata shorter than a selector");
        selector = bytes4(data);
        args = _slice(data, 4, data.length - 4);
    }

    function _slice(bytes memory data, uint256 start, uint256 length) internal pure returns (bytes memory out) {
        out = new bytes(length);
        for (uint256 i; i < length; ++i) {
            out[i] = data[start + i];
        }
    }

    function _word(bytes memory data, uint256 index) internal pure returns (uint256) {
        return uint256(bytes32(_slice(data, index * 32, 32)));
    }
}
