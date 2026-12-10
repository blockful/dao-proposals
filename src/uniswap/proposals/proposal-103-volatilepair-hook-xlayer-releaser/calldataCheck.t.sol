// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Vm } from "@forge-std/src/Vm.sol";
import { UNI_Governance } from "@uniswap/uniswap.t.sol";
import { IGovernor } from "@uniswap/interfaces/IGovernor.sol";
import { ICrossChainAccount, ICrossDomainMessenger } from "@uniswap/interfaces/ICrossChainGovernance.sol";
import { IDecayingThresholdSetter } from "@uniswap/interfaces/IDecayingThresholdSetter.sol";
import { ITokenJar } from "@uniswap/interfaces/ITokenJar.sol";
import { IV2Factory } from "@uniswap/interfaces/IV2Factory.sol";
import { IVolatilePairHook } from "@uniswap/interfaces/IVolatilePairHook.sol";

interface IOPStackL1Messenger {
    function OTHER_MESSENGER() external view returns (address);
    function messageNonce() external view returns (uint256);
    function portal() external view returns (address);
    function systemConfig() external view returns (address);
}

interface IOPStackSystemConfig {
    function l1CrossDomainMessenger() external view returns (address);
    function l2ChainId() external view returns (uint256);
}

interface IOPStackPortal {
    event TransactionDeposited(address indexed from, address indexed to, uint256 indexed version, bytes opaqueData);

    function systemConfig() external view returns (address);

    function depositTransaction(
        address to,
        uint256 value,
        uint64 gasLimit,
        bool isCreation,
        bytes calldata data
    )
        external
        payable;
}

contract Proposal_UNI_103_Volatilepair_Hook_Xlayer_Releaser_Test is UNI_Governance {
    uint256 constant expectedProposalId = 103;

    IVolatilePairHook public constant VOLATILE_PAIR_HOOK =
        IVolatilePairHook(0x000022Ec4eBD6b12294396E852E4C3876b253Cc0);
    address public constant NEW_IMPLEMENTATION = 0xd944fa96798916Fe72161ccaF0F30DF7bb220000;
    address public constant OLD_IMPLEMENTATION = 0x1DDbf7215be4F8A7623B9B1B0255C6e1E3F6c000;
    address public constant ETHEREUM_POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;
    address public constant POOL_INITIALIZER = 0xFc43582532E90Fa8726FE9cdb5FAd48f4e487d27;
    bytes32 public constant ETH_USDC_POOL_ID = 0x98316e8405502774a5d0a0761276b5d26505a8195c1905169864008d5e7a3eea;
    address public constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    uint24 public constant DYNAMIC_FEE_FLAG = 0x800000;
    int24 public constant ETH_USDC_TICK_SPACING = 4;
    bytes32 public constant DEFAULT_ADMIN_ROLE = bytes32(0);
    bytes32 public constant CONFIG_MANAGER_ROLE = keccak256("CONFIG_MANAGER_ROLE");
    bytes32 public constant POOL_INITIALIZER_ROLE = keccak256("POOL_INITIALIZER_ROLE");
    bytes32 public constant IMPLEMENTATION_SLOT = bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
    uint256 public constant MAX_TEMP_FEE_BLOCK_GAP = 1;

    ICrossDomainMessenger public constant XLAYER_L1_MESSENGER =
        ICrossDomainMessenger(0xF94B553F3602a03931e5D10CaB343C0968D793e3);
    address public constant XLAYER_PORTAL = 0x64057ad1DdAc804d0D26A7275b193D9DACa19993;
    address public constant XLAYER_L2_MESSENGER = 0x4200000000000000000000000000000000000007;
    uint160 public constant L1_TO_L2_ALIAS_OFFSET = uint160(0x1111000000000000000000000000000000001111);
    uint256 public constant XLAYER_CHAIN_ID = 196;
    address public constant XLAYER_V2_FACTORY = 0xDf38F24fE153761634Be942F9d859f3DBA857E95;
    address public constant XLAYER_CROSS_CHAIN_ACCOUNT = 0x044aAF330d7fD6AE683EEc5c1C1d1fFf5196B6b7;
    ITokenJar public constant XLAYER_TOKEN_JAR = ITokenJar(payable(0x8Dd8B6D56e4a4A158EDbBfE7f2f703B8FFC1a754));
    address public constant XLAYER_RELEASER = 0x6d01c9682925CfffC483872F27135Bfcec839f68;
    IDecayingThresholdSetter public constant DECAYING_THRESHOLD_SETTER =
        IDecayingThresholdSetter(0xeaa9e5a405F65C49A19bE5C2B02A3Eb2a0E63A13);
    uint32 public constant OP_MIN_GAS_LIMIT = 200_000;

    // Executed proposals that set the X Layer TokenJar (95) and CrossChainAccount (98) through the X Layer portal
    uint256 public constant FEE_ACTIVATION_PROPOSAL_ID = 95;
    uint256 public constant FEE_ACTIVATION_TOKEN_JAR_ACTION = 3;
    uint256 public constant ACCOUNT_MIGRATION_PROPOSAL_ID = 98;
    uint256 public constant ACCOUNT_MIGRATION_V2_ACTION = 5;

    bytes32 private feeConfigBefore;
    bytes32 private feeStateBefore;
    uint24 private bidFeeBefore;
    uint24 private askFeeBefore;
    uint256 private messageNonceBefore;
    uint256 private governorBalanceBefore;
    uint256 private timelockBalanceBefore;

    function _selectFork() public override {
        vm.createSelectFork({ blockNumber: 26_601_700, urlOrAlias: "mainnet" });
    }

    function _proposer() public pure override returns (address) {
        return 0x3c5E7c539a6F2151FCB4dcC717Bd8D9069A45337;
    }

    function _beforeProposal() public override {
        (, address onchainProposer,,,,,,,,) = governor.proposals(expectedProposalId);
        assertEq(onchainProposer, _proposer(), "Proposer differs from the chain");
        _assertDerivedCallsMatchChain();
        _assertOnchainPayloads();
        _assertXLayerAddresses();

        assertEq(_implementation(), OLD_IMPLEMENTATION, "Hook must run the current implementation before the upgrade");
        _assertHookRolesAndManager();
        // The current implementation has no maxTempFeeBlockGap getter
        vm.expectRevert();
        VOLATILE_PAIR_HOOK.maxTempFeeBlockGap();

        IVolatilePairHook newImplementation = IVolatilePairHook(NEW_IMPLEMENTATION);
        assertGt(NEW_IMPLEMENTATION.code.length, 0, "New implementation must be deployed");
        assertEq(newImplementation.proxiableUUID(), IMPLEMENTATION_SLOT, "New implementation must be UUPS");
        assertEq(newImplementation.poolManager(), ETHEREUM_POOL_MANAGER, "New implementation PoolManager mismatch");
        assertEq(newImplementation.maxTempFeeBlockGap(), MAX_TEMP_FEE_BLOCK_GAP, "New implementation gap must be 1");
        address outsider = makeAddr("outsider");
        vm.expectRevert(IVolatilePairHook.InvalidInitialization.selector);
        newImplementation.initialize(outsider, outsider, outsider);
        vm.expectRevert(IVolatilePairHook.UUPSUnauthorizedCallContext.selector);
        newImplementation.upgradeToAndCall(OLD_IMPLEMENTATION, bytes(""));

        assertGt(VOLATILE_PAIR_HOOK.feeConfig(ETH_USDC_POOL_ID).restingSpreadE6, 0, "ETH/USDC pool must be configured");
        assertEq(keccak256(abi.encode(_ethUsdcKey())), ETH_USDC_POOL_ID, "ETH/USDC pool key mismatch");
        (bidFeeBefore, askFeeBefore) = VOLATILE_PAIR_HOOK.getFee(_ethUsdcKey());
        feeConfigBefore = keccak256(abi.encode(VOLATILE_PAIR_HOOK.feeConfig(ETH_USDC_POOL_ID)));
        feeStateBefore = keccak256(abi.encode(VOLATILE_PAIR_HOOK.feeState(ETH_USDC_POOL_ID)));

        messageNonceBefore = IOPStackL1Messenger(address(XLAYER_L1_MESSENGER)).messageNonce();
        governorBalanceBefore = address(governor).balance;
        timelockBalanceBefore = address(timelock).balance;
        vm.recordLogs();
    }

    function _generateCallData()
        public
        override
        returns (address[] memory, uint256[] memory, string[] memory, bytes[] memory, string memory)
    {
        targets = new address[](3);
        values = new uint256[](3);
        calldatas = new bytes[](3);
        signatures = new string[](3);

        targets[0] = address(VOLATILE_PAIR_HOOK);
        calldatas[0] =
            abi.encodeWithSelector(IVolatilePairHook.upgradeToAndCall.selector, NEW_IMPLEMENTATION, bytes(""));

        targets[1] = address(XLAYER_L1_MESSENGER);
        calldatas[1] = _xLayerMessageCalldata(_setReleaserForward());

        targets[2] = address(XLAYER_L1_MESSENGER);
        calldatas[2] = _xLayerMessageCalldata(_startForward());

        proposalId = expectedProposalId;
        description = getDescriptionFromMarkdown();

        return (targets, values, signatures, calldatas, description);
    }

    function _setReleaserForward() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ICrossChainAccount.forward.selector,
            address(XLAYER_TOKEN_JAR),
            abi.encodeWithSelector(ITokenJar.setReleaser.selector, XLAYER_RELEASER)
        );
    }

    function _startForward() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ICrossChainAccount.forward.selector,
            address(DECAYING_THRESHOLD_SETTER),
            abi.encodeWithSelector(IDecayingThresholdSetter.start.selector)
        );
    }

    function _xLayerMessageCalldata(bytes memory forwardCall) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ICrossDomainMessenger.sendMessage.selector, XLAYER_CROSS_CHAIN_ACCOUNT, forwardCall, OP_MIN_GAS_LIMIT
        );
    }

    function _afterExecution() public override {
        assertEq(_implementation(), NEW_IMPLEMENTATION, "Hook must run the new implementation");
        assertEq(VOLATILE_PAIR_HOOK.maxTempFeeBlockGap(), MAX_TEMP_FEE_BLOCK_GAP, "maxTempFeeBlockGap must be 1");
        _assertHookRolesAndManager();
        assertEq(
            keccak256(abi.encode(VOLATILE_PAIR_HOOK.feeConfig(ETH_USDC_POOL_ID))),
            feeConfigBefore,
            "ETH/USDC fee config must survive the upgrade"
        );
        assertEq(
            keccak256(abi.encode(VOLATILE_PAIR_HOOK.feeState(ETH_USDC_POOL_ID))),
            feeStateBefore,
            "ETH/USDC fee state must survive the upgrade"
        );
        assertEq(address(governor).balance, governorBalanceBefore, "Governor ETH must not change");
        assertEq(address(timelock).balance, timelockBalanceBefore, "Timelock ETH must not change");

        // No swap since the snapshot, so only the temporary fee may drop and the quote returns to the resting spread
        (uint24 bidFee, uint24 askFee) = VOLATILE_PAIR_HOOK.getFee(_ethUsdcKey());
        assertEq(
            uint256(bidFee) + askFee,
            VOLATILE_PAIR_HOOK.feeConfig(ETH_USDC_POOL_ID).restingSpreadE6,
            "Past the block gap the quote must carry no temporary fee"
        );
        assertLe(bidFee, bidFeeBefore, "Bid fee must not rise");
        assertLe(askFee, askFeeBefore, "Ask fee must not rise");
        assertTrue(bidFee == bidFeeBefore || askFee == askFeeBefore, "Only the temporary fee side may change");

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(
            _countLogs(
                logs,
                address(VOLATILE_PAIR_HOOK),
                IVolatilePairHook.Upgraded.selector,
                1,
                bytes32(uint256(uint160(NEW_IMPLEMENTATION)))
            ),
            1,
            "Hook must emit one Upgraded event for the new implementation"
        );
        bytes32 deposited = IOPStackPortal.TransactionDeposited.selector;
        assertEq(
            _countLogs(logs, XLAYER_PORTAL, deposited, 0, deposited), 2, "X Layer portal must enqueue two deposits"
        );
        assertEq(
            _countLogs(logs, XLAYER_PORTAL, deposited, 1, bytes32(uint256(_aliased(address(XLAYER_L1_MESSENGER))))),
            2,
            "Both deposits must come from the aliased L1 messenger"
        );
        assertEq(
            _countLogs(logs, XLAYER_PORTAL, deposited, 2, bytes32(uint256(uint160(XLAYER_L2_MESSENGER)))),
            2,
            "Both deposits must reach the L2 messenger"
        );
        _assertSentMessages(logs);

        address[2] memory nonAdmins = [makeAddr("outsider"), POOL_INITIALIZER];
        for (uint256 i = 0; i < nonAdmins.length; i++) {
            vm.prank(nonAdmins[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    IVolatilePairHook.AccessControlUnauthorizedAccount.selector, nonAdmins[i], DEFAULT_ADMIN_ROLE
                )
            );
            VOLATILE_PAIR_HOOK.upgradeToAndCall(OLD_IMPLEMENTATION, bytes(""));
        }
    }

    function _ethUsdcKey() internal pure returns (IVolatilePairHook.PoolKey memory) {
        return IVolatilePairHook.PoolKey(
            address(0), USDC, DYNAMIC_FEE_FLAG, ETH_USDC_TICK_SPACING, address(VOLATILE_PAIR_HOOK)
        );
    }

    function _aliased(address l1Address) internal pure returns (uint160 l2Address) {
        unchecked {
            l2Address = uint160(l1Address) + L1_TO_L2_ALIAS_OFFSET;
        }
    }

    function _assertDerivedCallsMatchChain() internal {
        (address[] memory t, uint256[] memory v, string[] memory s, bytes[] memory c) =
            governor.getActions(expectedProposalId);
        assertEq(t.length, targets.length, "Action count differs from the chain");
        for (uint256 i = 0; i < t.length; i++) {
            string memory index = vm.toString(i);
            assertEq(t[i], targets[i], string.concat("Target differs from the chain at ", index));
            assertEq(v[i], values[i], string.concat("Value differs from the chain at ", index));
            assertEq(s[i], signatures[i], string.concat("Signature differs from the chain at ", index));
            assertEq(c[i], calldatas[i], string.concat("Calldata differs from the chain at ", index));
        }
    }

    function _assertOnchainPayloads() internal {
        (,,, bytes[] memory c) = governor.getActions(expectedProposalId);

        assertEq(bytes4(c[0]), IVolatilePairHook.upgradeToAndCall.selector, "Call 0 must upgrade the hook");
        (address implementation, bytes memory initData) = abi.decode(_args(c[0]), (address, bytes));
        assertEq(implementation, NEW_IMPLEMENTATION, "Call 0 implementation mismatch");
        assertEq(initData.length, 0, "Call 0 must not pass initializer data");

        (address jar, bytes memory releaserCall) = _decodeXLayerMessage(c[1]);
        assertEq(jar, address(XLAYER_TOKEN_JAR), "Call 1 must reach the X Layer TokenJar");
        assertEq(releaserCall.length, 36, "Call 1 must forward one address argument");
        assertEq(bytes4(releaserCall), ITokenJar.setReleaser.selector, "Call 1 must call setReleaser");
        assertEq(abi.decode(_args(releaserCall), (address)), XLAYER_RELEASER, "Call 1 releaser mismatch");

        (address setter, bytes memory startCall) = _decodeXLayerMessage(c[2]);
        assertEq(setter, address(DECAYING_THRESHOLD_SETTER), "Call 2 must reach the DecayingThresholdSetter");
        assertEq(startCall.length, 4, "Call 2 must forward no arguments");
        assertEq(bytes4(startCall), IDecayingThresholdSetter.start.selector, "Call 2 must call start");
    }

    function _decodeXLayerMessage(bytes memory callData) internal returns (address target, bytes memory data) {
        assertEq(bytes4(callData), ICrossDomainMessenger.sendMessage.selector, "Bridge call must be sendMessage");
        (address receiver, bytes memory message, uint32 minGasLimit) =
            abi.decode(_args(callData), (address, bytes, uint32));
        assertEq(receiver, XLAYER_CROSS_CHAIN_ACCOUNT, "Message must reach the X Layer CrossChainAccount");
        assertEq(minGasLimit, OP_MIN_GAS_LIMIT, "Message minimum gas limit mismatch");
        assertEq(bytes4(message), ICrossChainAccount.forward.selector, "Message must call forward");
        (target, data) = abi.decode(_args(message), (address, bytes));
    }

    function _assertXLayerAddresses() internal {
        IOPStackL1Messenger messenger = IOPStackL1Messenger(address(XLAYER_L1_MESSENGER));
        IOPStackSystemConfig systemConfig = IOPStackSystemConfig(messenger.systemConfig());
        assertEq(messenger.portal(), XLAYER_PORTAL, "X Layer portal mismatch");
        assertEq(messenger.OTHER_MESSENGER(), XLAYER_L2_MESSENGER, "X Layer L2 messenger mismatch");
        assertEq(systemConfig.l2ChainId(), XLAYER_CHAIN_ID, "Messenger must serve X Layer (chain 196)");
        assertEq(
            systemConfig.l1CrossDomainMessenger(),
            address(XLAYER_L1_MESSENGER),
            "X Layer SystemConfig must name this messenger"
        );
        assertEq(
            IOPStackPortal(XLAYER_PORTAL).systemConfig(),
            address(systemConfig),
            "X Layer portal and messenger must share the SystemConfig"
        );

        (address factory, bytes memory factoryCall) =
            _xLayerDeposit(FEE_ACTIVATION_PROPOSAL_ID, FEE_ACTIVATION_TOKEN_JAR_ACTION);
        assertEq(factory, XLAYER_V2_FACTORY, "Proposal 95 action must target the X Layer V2 factory");
        assertEq(
            factoryCall,
            abi.encodeWithSelector(IV2Factory.setFeeTo.selector, address(XLAYER_TOKEN_JAR)),
            "TokenJar must be the X Layer fee recipient set by Proposal 95"
        );

        (factory, factoryCall) = _xLayerDeposit(ACCOUNT_MIGRATION_PROPOSAL_ID, ACCOUNT_MIGRATION_V2_ACTION);
        assertEq(factory, XLAYER_V2_FACTORY, "Proposal 98 action must target the X Layer V2 factory");
        assertEq(
            factoryCall,
            abi.encodeWithSelector(IV2Factory.setFeeToSetter.selector, XLAYER_CROSS_CHAIN_ACCOUNT),
            "CrossChainAccount must be the X Layer governance account set by Proposal 98"
        );
    }

    function _xLayerDeposit(uint256 id, uint256 index) internal returns (address to, bytes memory data) {
        assertEq(
            IGovernor.ProposalState.unwrap(governor.state(id)),
            uint8(ProposalState.Executed),
            "Source proposal must be executed"
        );
        (address[] memory t,,, bytes[] memory c) = governor.getActions(id);
        assertEq(t[index], XLAYER_PORTAL, "Source action must use the X Layer portal");
        assertEq(bytes4(c[index]), IOPStackPortal.depositTransaction.selector, "Source action must be a deposit");
        (to,,,, data) = abi.decode(_args(c[index]), (address, uint256, uint64, bool, bytes));
    }

    function _assertHookRolesAndManager() internal {
        assertTrue(VOLATILE_PAIR_HOOK.hasRole(DEFAULT_ADMIN_ROLE, address(timelock)), "Timelock must be the hook admin");
        assertTrue(
            VOLATILE_PAIR_HOOK.hasRole(CONFIG_MANAGER_ROLE, address(timelock)), "Timelock must be the config manager"
        );
        assertTrue(
            VOLATILE_PAIR_HOOK.hasRole(POOL_INITIALIZER_ROLE, POOL_INITIALIZER), "Pool initializer role must not change"
        );
        assertEq(VOLATILE_PAIR_HOOK.poolManager(), ETHEREUM_POOL_MANAGER, "Hook PoolManager must not change");
    }

    function _assertSentMessages(Vm.Log[] memory logs) internal {
        bytes[] memory expected = new bytes[](2);
        expected[0] = _setReleaserForward();
        expected[1] = _startForward();
        uint256 sent;
        for (uint256 i = 0; i < logs.length; i++) {
            Vm.Log memory entry = logs[i];
            if (entry.emitter != address(XLAYER_L1_MESSENGER) || entry.topics.length == 0) continue;
            if (entry.topics[0] != ICrossDomainMessenger.SentMessage.selector) continue;
            assertLt(sent, expected.length, "X Layer must receive only two messages");
            (address sender, bytes memory message, uint256 nonce, uint256 gasLimit) =
                abi.decode(entry.data, (address, bytes, uint256, uint256));
            assertEq(entry.topics[1], bytes32(uint256(uint160(XLAYER_CROSS_CHAIN_ACCOUNT))), "Message target mismatch");
            assertEq(sender, address(timelock), "Message sender must be the Timelock");
            assertEq(message, expected[sent], "Message payload or order mismatch");
            assertEq(nonce, messageNonceBefore + sent, "Message nonce mismatch");
            assertEq(gasLimit, OP_MIN_GAS_LIMIT, "Message gas limit mismatch");
            sent++;
        }
        assertEq(sent, expected.length, "X Layer must receive exactly two messages");
    }

    function _countLogs(
        Vm.Log[] memory logs,
        address emitter,
        bytes32 topic0,
        uint256 position,
        bytes32 topic
    )
        internal
        pure
        returns (uint256 count)
    {
        for (uint256 i = 0; i < logs.length; i++) {
            Vm.Log memory entry = logs[i];
            if (entry.emitter != emitter || entry.topics.length <= position) continue;
            if (entry.topics[0] == topic0 && entry.topics[position] == topic) count++;
        }
    }

    function _implementation() internal view returns (address) {
        return address(uint160(uint256(vm.load(address(VOLATILE_PAIR_HOOK), IMPLEMENTATION_SLOT))));
    }

    function _args(bytes memory callData) internal pure returns (bytes memory out) {
        out = new bytes(callData.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = callData[i + 4];
        }
    }

    function _isProposalSubmitted() public pure override returns (bool) {
        return true;
    }

    function dirPath() public pure override returns (string memory) {
        return "src/uniswap/proposals/proposal-103-volatilepair-hook-xlayer-releaser";
    }
}
