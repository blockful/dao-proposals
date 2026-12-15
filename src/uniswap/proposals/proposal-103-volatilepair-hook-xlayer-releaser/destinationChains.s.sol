// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { Test } from "@forge-std/src/Test.sol";
import { Vm } from "@forge-std/src/Vm.sol";
import { console2 } from "@forge-std/src/console2.sol";
import { IGovernor } from "@uniswap/interfaces/IGovernor.sol";
import { ITokenJar } from "@uniswap/interfaces/ITokenJar.sol";
import { ICrossChainAccount, ICrossDomainMessenger } from "@uniswap/interfaces/ICrossChainGovernance.sol";
import { IV3FeeAdapter } from "@uniswap/interfaces/IV3FeeAdapter.sol";

interface IL2ERC20 {
    function balanceOf(address account) external view returns (uint256);
    function totalSupply() external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
}

interface IL2WrappedToken is IL2ERC20 {
    function mint(address to, uint256 value) external;
    function bridgeAddress() external view returns (address);
}

interface IL2XLayerReleaser {
    function release(uint256 nonce, address[] calldata assets, address recipient) external;
    function setThreshold(uint256 threshold) external;
    function setThresholdSetter(address thresholdSetter) external;
    function transferOwnership(address newOwner) external;
    function owner() external view returns (address);
    function threshold() external view returns (uint256);
    function thresholdSetter() external view returns (address);
    function nonce() external view returns (uint256);
    function TOKEN_JAR() external view returns (address);
    function RESOURCE() external view returns (address);
    function RESOURCE_RECIPIENT() external view returns (address);
    function BRIDGE() external view returns (address);
    function L1_RESOURCE() external view returns (address);
}

interface IL2DecayingThresholdSetter {
    error Unauthorized();
    error NotStarted();
    error ReleaserNotActive();
    error ControlAlreadyReturned();

    function RELEASER() external view returns (address);
    function GOVERNANCE() external view returns (address);
    function START_THRESHOLD() external view returns (uint256);
    function FLOOR_THRESHOLD() external view returns (uint256);
    function HALF_LIFE() external view returns (uint256);
    function startTime() external view returns (uint256);
    function controlReturned() external view returns (bool);
    function currentThreshold() external view returns (uint256);
    function start() external;
    function poke() external returns (uint256);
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
    function successfulMessages(bytes32 versionedHash) external view returns (bool);
    function failedMessages(bytes32 versionedHash) external view returns (bool);
    function xDomainMessageSender() external view returns (address);
    function OTHER_MESSENGER() external view returns (address);
    function PORTAL() external view returns (address);
    function systemConfig() external view returns (address);
    function baseGas(bytes calldata message, uint32 minGasLimit) external view returns (uint64);
}

interface IL2CrossChainAccount {
    function messenger() external view returns (address);
    function l1Owner() external view returns (address);
}

interface IL2OptimismPortal {
    event TransactionDeposited(address indexed from, address indexed to, uint256 indexed version, bytes opaqueData);

    function systemConfig() external view returns (address);
}

interface IL2SystemConfig {
    function l2ChainId() external view returns (uint256);
}

interface IL2AgglayerBridge {
    event BridgeEvent(
        uint8 leafType,
        uint32 originNetwork,
        address originAddress,
        uint32 destinationNetwork,
        address destinationAddress,
        uint256 amount,
        bytes metadata,
        uint32 depositCount
    );

    function wrappedTokenToTokenInfo(address wrappedToken) external view returns (uint32, address);
    function depositCount() external view returns (uint256);
    function networkID() external view returns (uint32);
    function isEmergencyState() external view returns (bool);
}

interface IL2V2Factory {
    function feeTo() external view returns (address);
    function feeToSetter() external view returns (address);
}

interface IL2V3Factory {
    function owner() external view returns (address);
}

interface IL2V3Pool {
    function protocolFees() external view returns (uint128, uint128);
}

interface IL2V4PoolManager {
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

    event Swap(
        bytes32 indexed id,
        address indexed sender,
        int128 amount0,
        int128 amount1,
        uint160 sqrtPriceX96,
        uint128 liquidity,
        int24 tick,
        uint24 fee
    );

    function unlock(bytes calldata data) external returns (bytes memory);
    function swap(PoolKey memory key, SwapParams memory params, bytes calldata hookData) external returns (int256);
    function settle() external payable returns (uint256);
    function sync(address currency) external;
    function take(address currency, address to, uint256 amount) external;
    function extsload(bytes32 slot) external view returns (bytes32);
}

interface IL2AccessControl {
    function hasRole(bytes32 role, address account) external view returns (bool);
    function getRoleAdmin(bytes32 role) external view returns (bytes32);
    function grantRole(bytes32 role, address account) external;
    function revokeRole(bytes32 role, address account) external;
    function renounceRole(bytes32 role, address callerConfirmation) external;
}

interface IL2VolatilePairHook {
    struct FeeConfig {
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

    struct FeeState {
        uint40 blockNumber;
        uint160 sqrtPriceTopX96;
        uint24 askPermFeeE6;
        uint24 tempFeeE6;
        bool tempOnBid;
    }

    event Upgraded(address indexed implementation);
    event FeeStateUpdated(
        bytes32 indexed poolId,
        uint40 blockNumber,
        uint160 sqrtPriceTopX96,
        uint24 askPermFeeE6,
        uint24 bidPermFeeE6,
        uint24 tempFeeE6,
        bool tempOnBid
    );

    function upgradeToAndCall(address newImplementation, bytes calldata data) external payable;
    function poolManager() external view returns (address);
    function maxTempFeeBlockGap() external view returns (uint256);
    function CONFIG_MANAGER_ROLE() external view returns (bytes32);
    function POOL_INITIALIZER_ROLE() external view returns (bytes32);
    function UPGRADE_INTERFACE_VERSION() external view returns (string memory);
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
    function getHookPermissions() external view returns (bool[14] memory);
    function feeConfig(bytes32 poolId) external view returns (FeeConfig memory);
    function feeState(bytes32 poolId) external view returns (FeeState memory);
    function getFee(IL2V4PoolManager.PoolKey calldata key) external view returns (uint24, uint24);
}

contract Proposal103EthUsdcSwapper {
    uint160 internal constant MIN_SQRT_PRICE_LIMIT = 4_295_128_740;
    uint160 internal constant MAX_SQRT_PRICE_LIMIT = 1_461_446_703_485_210_103_287_273_052_203_988_822_378_723_970_341;

    IL2V4PoolManager internal immutable manager;

    constructor(IL2V4PoolManager _manager) {
        manager = _manager;
    }

    receive() external payable { }

    function swapExactIn(
        IL2V4PoolManager.PoolKey memory key,
        bool zeroForOne,
        uint256 amountIn
    )
        external
        returns (int256 delta)
    {
        delta = abi.decode(manager.unlock(abi.encode(key, zeroForOne, amountIn)), (int256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(manager), "only manager");
        (IL2V4PoolManager.PoolKey memory key, bool zeroForOne, uint256 amountIn) =
            abi.decode(data, (IL2V4PoolManager.PoolKey, bool, uint256));
        int256 delta = manager.swap(
            key,
            IL2V4PoolManager.SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? MIN_SQRT_PRICE_LIMIT : MAX_SQRT_PRICE_LIMIT
            }),
            ""
        );
        _settleOrTake(key.currency0, int128(delta >> 128));
        _settleOrTake(key.currency1, int128(delta));
        return abi.encode(delta);
    }

    function _settleOrTake(address currency, int128 amount) internal {
        if (amount < 0) {
            uint256 owed = uint256(uint128(-amount));
            if (currency == address(0)) {
                manager.settle{ value: owed }();
            } else {
                manager.sync(currency);
                require(IL2ERC20(currency).transfer(address(manager), owed), "transfer failed");
                manager.settle();
            }
        } else if (amount > 0) {
            manager.take(currency, address(this), uint256(uint128(amount)));
        }
    }
}

/// @notice Executes every action of Uniswap Proposal 103 on forks of the chains it reaches: the VolatilePair hook
/// upgrade on Ethereum and the two OP Stack messages to the X Layer CrossChainAccount, decoded from
/// governor.getActions(103) and from the deposit transactions the L1 messenger emits for them.
contract Proposal_UNI_103_DestinationChains is Test {
    struct SwapResult {
        uint24 fee;
        bool newBlockState;
        uint24 tempFeeE6;
        bool tempOnBid;
    }

    struct BridgeLeaf {
        uint8 leafType;
        uint32 originNetwork;
        address originAddress;
        uint32 destinationNetwork;
        address destinationAddress;
        uint256 amount;
        uint32 depositCount;
    }

    uint256 internal constant PINNED_MAINNET_FORK_BLOCK = 26_601_744;
    uint256 internal constant PINNED_XLAYER_FORK_BLOCK = 78_160_105;
    uint256 internal constant PROPOSAL_ID = 103;
    uint8 internal constant PROPOSAL_STATE_ACTIVE = 1;
    uint8 internal constant PROPOSAL_STATE_SUCCEEDED = 4;
    uint8 internal constant PROPOSAL_STATE_QUEUED = 5;

    IGovernor internal constant GOVERNOR = IGovernor(0x408ED6354d4973f66138C91495F2f2FCbd8724C3);
    address internal constant TIMELOCK = 0x1a9C8182C09F50C8318d769245beA52c32BE35BC;
    address internal constant UNI = 0x1f9840a85d5aF5bf1D1762F925BDADdC4201F984;

    address internal constant HOOK = 0x000022Ec4eBD6b12294396E852E4C3876b253Cc0;
    address internal constant OLD_IMPLEMENTATION = 0x1DDbf7215be4F8A7623B9B1B0255C6e1E3F6c000;
    address internal constant NEW_IMPLEMENTATION = 0xd944fa96798916Fe72161ccaF0F30DF7bb220000;
    address internal constant POOL_INITIALIZER = 0xFc43582532E90Fa8726FE9cdb5FAd48f4e487d27;
    address internal constant POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;
    address internal constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    bytes32 internal constant ETH_USDC_POOL_ID = 0x98316e8405502774a5d0a0761276b5d26505a8195c1905169864008d5e7a3eea;
    uint24 internal constant DYNAMIC_FEE_FLAG = 0x800000;
    int24 internal constant ETH_USDC_TICK_SPACING = 4;
    bytes32 internal constant POOLS_SLOT = bytes32(uint256(6));
    uint256 internal constant MAX_TEMP_FEE_BLOCK_GAP = 1;
    uint256 internal constant LARGE_SELL = 50 ether;
    uint256 internal constant SMALL_BUY = 1000e6;

    address internal constant XLAYER_L1_MESSENGER = 0xF94B553F3602a03931e5D10CaB343C0968D793e3;
    address internal constant XLAYER_PORTAL = 0x64057ad1DdAc804d0D26A7275b193D9DACa19993;
    uint256 internal constant XLAYER_CHAIN_ID = 196;
    uint160 internal constant L1_TO_L2_ALIAS_OFFSET = uint160(0x1111000000000000000000000000000000001111);
    uint32 internal constant OP_MIN_GAS_LIMIT = 200_000;

    address internal constant L2_MESSENGER = 0x4200000000000000000000000000000000000007;
    address internal constant XLAYER_CROSS_CHAIN_ACCOUNT = 0x044aAF330d7fD6AE683EEc5c1C1d1fFf5196B6b7;
    address internal constant XLAYER_TOKEN_JAR = 0x8Dd8B6D56e4a4A158EDbBfE7f2f703B8FFC1a754;
    address internal constant XLAYER_OLD_RELEASER = 0xe122E231cb52aea99690963Fd73E91e33E97468f;
    address internal constant XLAYER_RELEASER = 0x6d01c9682925CfffC483872F27135Bfcec839f68;
    address internal constant DECAYING_THRESHOLD_SETTER = 0xeaa9e5a405F65C49A19bE5C2B02A3Eb2a0E63A13;
    address internal constant XLAYER_UNI = 0x2548C94A3092494dB3aF864cc2cF781a72f55678;
    address internal constant XLAYER_OP_UNI = 0x57FB37d035e6Ad0E687E0a50dC3F515691deB815;
    address internal constant AGGLAYER_BRIDGE = 0x2a3DD3EB832aF982ec71669E178424b10Dca2EDe;
    address internal constant XLAYER_V2_FACTORY = 0xDf38F24fE153761634Be942F9d859f3DBA857E95;
    address internal constant XLAYER_V3_FACTORY = 0x4B2ab38DBF28D31D467aA8993f6c2585981D6804;
    address internal constant XLAYER_V3_FEE_ADAPTER = 0x6A88EF2e6511CAFfE2D006e260e7A5d1E7D4d7D7;
    address internal constant XLAYER_WOKB = 0xe538905cf8410324e03A5A23C1c177a474D59b2b;
    address internal constant XLAYER_USDT0 = 0x779Ded0c9e1022225f8E0630b35a9b54bE713736;
    address internal constant XLAYER_WOKB_USDT0_POOL = 0xe3BE6A0137f1b0602Fc1a4841686f43B340a5082;
    address internal constant BURN_ADDRESS = 0x000000000000000000000000000000000000dEaD;
    uint32 internal constant AGGLAYER_ETHEREUM_NETWORK = 0;
    uint32 internal constant AGGLAYER_XLAYER_NETWORK = 3;
    uint8 internal constant AGGLAYER_ASSET_LEAF = 0;
    uint256 internal constant START_THRESHOLD = 400_000e18;
    uint256 internal constant FLOOR_THRESHOLD = 2000e18;
    uint256 internal constant OLD_RELEASER_THRESHOLD = 2000e18;
    uint256 internal constant HALF_LIFE = 2 days;

    address[] internal onchainTargets;
    uint256[] internal onchainValues;
    bytes[] internal onchainCalldatas;
    bytes[2] internal xlayerMessages;
    uint256[2] internal sentNonces;
    bytes[2] internal depositData;
    uint64[2] internal depositGasLimits;
    bytes32 internal hookViewsBefore;
    uint24 internal sellFeeBefore;
    uint24 internal buyFeeBefore;
    uint256 internal releaseSupplyBefore;
    uint256 internal releaseDepositCountBefore;

    function run() external {
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"), _mainnetForkBlock());
        _readProposalFromGovernor();
        _ethereumLeg();

        vm.createSelectFork(vm.envString("XLAYER_RPC_URL"), _xlayerForkBlock());
        _xlayerPreState();
        uint256 beforeDelivery = vm.snapshotState();
        _xlayerDeliverInOrder();
        uint256 afterDelivery = vm.snapshotState();
        _xlayerReleaseAtStart();
        vm.revertToState(afterDelivery);
        _xlayerDecaySchedule();
        vm.revertToState(beforeDelivery);
        _xlayerOutOfOrder();
        vm.revertToState(beforeDelivery);
        _xlayerThirdPartiesBetweenMessages();
        console2.log("== Proposal 103 destination legs executed");
    }

    /// @dev Pinned blocks reproduce the logged run; export MAINNET_FORK_BLOCK / XLAYER_FORK_BLOCK to re-run on newer
    /// blocks, since public X Layer RPCs keep little history.
    function _mainnetForkBlock() internal view returns (uint256) {
        return vm.envOr("MAINNET_FORK_BLOCK", PINNED_MAINNET_FORK_BLOCK);
    }

    function _xlayerForkBlock() internal view returns (uint256) {
        return vm.envOr("XLAYER_FORK_BLOCK", PINNED_XLAYER_FORK_BLOCK);
    }

    // ---------------------------------------------------------------- Ethereum

    function _readProposalFromGovernor() internal {
        uint8 state = IGovernor.ProposalState.unwrap(GOVERNOR.state(PROPOSAL_ID));
        assertTrue(
            state == PROPOSAL_STATE_ACTIVE || state == PROPOSAL_STATE_SUCCEEDED || state == PROPOSAL_STATE_QUEUED,
            "103 must be Active, Succeeded or Queued (not yet executed)"
        );
        console2.log("mainnet fork block / proposal 103 state", block.number, state);
        (address[] memory targets, uint256[] memory values, string[] memory signatures, bytes[] memory calldatas) =
            GOVERNOR.getActions(PROPOSAL_ID);
        assertEq(targets.length, 3, "103 has three actions");
        for (uint256 i; i < targets.length; i++) {
            assertEq(values[i], 0, "no action sends ETH");
            assertEq(bytes(signatures[i]).length, 0, "actions carry full calldata");
            onchainTargets.push(targets[i]);
            onchainValues.push(values[i]);
            onchainCalldatas.push(calldatas[i]);
        }

        assertEq(targets[0], HOOK, "action 0 targets the VolatilePair hook proxy");
        assertEq(_selector(calldatas[0]), IL2VolatilePairHook.upgradeToAndCall.selector, "action 0 selector");
        (address implementation, bytes memory initData) = abi.decode(_args(calldatas[0]), (address, bytes));
        assertEq(implementation, NEW_IMPLEMENTATION, "action 0 implementation");
        assertEq(initData.length, 0, "action 0 has no initializer call");

        for (uint256 i = 1; i < 3; i++) {
            assertEq(targets[i], XLAYER_L1_MESSENGER, "X Layer L1 messenger");
            assertEq(_selector(calldatas[i]), ICrossDomainMessenger.sendMessage.selector, "sendMessage selector");
            (address target, bytes memory message, uint32 minGasLimit) =
                abi.decode(_args(calldatas[i]), (address, bytes, uint32));
            assertEq(target, XLAYER_CROSS_CHAIN_ACCOUNT, "message target is the X Layer CrossChainAccount");
            assertEq(minGasLimit, OP_MIN_GAS_LIMIT, "minGasLimit");
            assertEq(_selector(message), ICrossChainAccount.forward.selector, "forward selector");
            xlayerMessages[i - 1] = message;
        }

        (address target0, bytes memory data0) = abi.decode(_args(xlayerMessages[0]), (address, bytes));
        assertEq(target0, XLAYER_TOKEN_JAR, "message 1 target");
        assertEq(_selector(data0), ITokenJar.setReleaser.selector, "message 1 selector");
        assertEq(data0.length, 36, "message 1 has one argument");
        assertEq(abi.decode(_args(data0), (address)), XLAYER_RELEASER, "message 1 releaser");

        (address target1, bytes memory data1) = abi.decode(_args(xlayerMessages[1]), (address, bytes));
        assertEq(target1, DECAYING_THRESHOLD_SETTER, "message 2 target");
        assertEq(data1.length, 4, "message 2 has no arguments");
        assertEq(_selector(data1), IL2DecayingThresholdSetter.start.selector, "message 2 selector");

        IL2CrossDomainMessenger l1Messenger = IL2CrossDomainMessenger(XLAYER_L1_MESSENGER);
        assertEq(l1Messenger.PORTAL(), XLAYER_PORTAL, "L1 messenger portal");
        assertEq(l1Messenger.OTHER_MESSENGER(), L2_MESSENGER, "L1 messenger counterpart");
        assertEq(IL2OptimismPortal(XLAYER_PORTAL).systemConfig(), l1Messenger.systemConfig(), "portal config");
        assertEq(IL2SystemConfig(l1Messenger.systemConfig()).l2ChainId(), XLAYER_CHAIN_ID, "messenger is X Layer");

        console2.log("governor.getActions(103) decoded at mainnet block", block.number);
        console2.log("  0: hook.upgradeToAndCall(new implementation, empty data)", implementation);
        console2.log("  1: X Layer message -> TokenJar.setReleaser", abi.decode(_args(data0), (address)));
        console2.log("  2: X Layer message -> DecayingThresholdSetter.start()", target1);
    }

    function _ethereumLeg() internal {
        console2.log("== Ethereum leg: VolatilePair hook upgrade");
        _hookPreState();
        bool cleanStart = _noExpiredTempFee(_mainnetForkBlock() + 1);
        uint256 beforeUpgrade = vm.snapshotState();
        SwapResult[3] memory current = _swapScenario("swaps with the current implementation");
        vm.revertToState(beforeUpgrade);
        _executeProposalAsTimelock();
        _hookPostState();
        SwapResult[3] memory upgraded = _swapScenario("swaps with the new implementation");
        _compareSwapScenarios(current, upgraded, cleanStart);
    }

    function _noExpiredTempFee(uint256 blockNumber) internal view returns (bool) {
        IL2VolatilePairHook.FeeState memory s = IL2VolatilePairHook(HOOK).feeState(ETH_USDC_POOL_ID);
        return s.tempFeeE6 == 0 || blockNumber - s.blockNumber <= MAX_TEMP_FEE_BLOCK_GAP;
    }

    function _hookPreState() internal {
        assertEq(keccak256(abi.encode(_ethUsdcKey())), ETH_USDC_POOL_ID, "pool key matches the ETH/USDC pool id");
        assertEq(_implementation(), OLD_IMPLEMENTATION, "hook implementation before");
        assertGt(NEW_IMPLEMENTATION.code.length, 0, "new implementation has code");
        assertEq(IL2VolatilePairHook(NEW_IMPLEMENTATION).poolManager(), POOL_MANAGER, "new implementation manager");
        assertEq(
            IL2VolatilePairHook(NEW_IMPLEMENTATION).maxTempFeeBlockGap(),
            MAX_TEMP_FEE_BLOCK_GAP,
            "new implementation gap"
        );
        (bool hasGap,) = HOOK.staticcall(abi.encodeCall(IL2VolatilePairHook.maxTempFeeBlockGap, ()));
        assertFalse(hasGap, "current implementation has no maxTempFeeBlockGap");
        _assertHookRoles();
        hookViewsBefore = keccak256(_hookViews());
        (sellFeeBefore, buyFeeBefore) = IL2VolatilePairHook(HOOK).getFee(_ethUsdcKey());
        _logHook("before");
    }

    function _hookPostState() internal view {
        assertEq(_implementation(), NEW_IMPLEMENTATION, "hook implementation after");
        assertEq(
            IL2VolatilePairHook(HOOK).maxTempFeeBlockGap(), MAX_TEMP_FEE_BLOCK_GAP, "maxTempFeeBlockGap on Ethereum"
        );
        _assertHookRoles();
        assertEq(keccak256(_hookViews()), hookViewsBefore, "every other hook getter is unchanged");
        (uint24 sellFee, uint24 buyFee) = IL2VolatilePairHook(HOOK).getFee(_ethUsdcKey());
        if (_noExpiredTempFee(block.number)) {
            assertEq(sellFee, sellFeeBefore, "sell fee unchanged while the temporary fee still applies");
            assertEq(buyFee, buyFeeBefore, "buy fee unchanged while the temporary fee still applies");
        } else {
            assertLe(sellFee, sellFeeBefore, "an expired temporary fee can only lower the sell fee");
            assertLe(buyFee, buyFeeBefore, "an expired temporary fee can only lower the buy fee");
        }
        _logHook("after");
    }

    function _assertHookRoles() internal view {
        IL2AccessControl hook = IL2AccessControl(HOOK);
        bytes32 configManager = keccak256("CONFIG_MANAGER_ROLE");
        bytes32 poolInitializer = keccak256("POOL_INITIALIZER_ROLE");
        assertEq(IL2VolatilePairHook(HOOK).CONFIG_MANAGER_ROLE(), configManager, "config manager role id");
        assertEq(IL2VolatilePairHook(HOOK).POOL_INITIALIZER_ROLE(), poolInitializer, "pool initializer role id");
        assertTrue(hook.hasRole(bytes32(0), TIMELOCK), "Timelock is the hook admin");
        assertTrue(hook.hasRole(configManager, TIMELOCK), "Timelock is the config manager");
        assertTrue(hook.hasRole(poolInitializer, POOL_INITIALIZER), "pool initializer role holder");
        assertEq(hook.getRoleAdmin(configManager), bytes32(0), "config manager admin role");
        assertEq(hook.getRoleAdmin(poolInitializer), bytes32(0), "pool initializer admin role");
        assertEq(IL2VolatilePairHook(HOOK).poolManager(), POOL_MANAGER, "hook pool manager");
    }

    function _hookViews() internal view returns (bytes memory out) {
        bytes[] memory calls = new bytes[](10);
        calls[0] = abi.encodeCall(IL2VolatilePairHook.poolManager, ());
        calls[1] = abi.encodeCall(IL2VolatilePairHook.feeConfig, (ETH_USDC_POOL_ID));
        calls[2] = abi.encodeCall(IL2VolatilePairHook.feeState, (ETH_USDC_POOL_ID));
        calls[3] = abi.encodeCall(IL2VolatilePairHook.getHookPermissions, ());
        calls[4] = abi.encodeCall(IL2VolatilePairHook.CONFIG_MANAGER_ROLE, ());
        calls[5] = abi.encodeCall(IL2VolatilePairHook.POOL_INITIALIZER_ROLE, ());
        calls[6] = abi.encodeCall(IL2VolatilePairHook.UPGRADE_INTERFACE_VERSION, ());
        calls[7] = abi.encodeCall(IL2VolatilePairHook.supportsInterface, (type(IL2AccessControl).interfaceId));
        calls[8] = abi.encodeCall(IL2AccessControl.hasRole, (bytes32(0), TIMELOCK));
        calls[9] = abi.encodeCall(IL2AccessControl.hasRole, (keccak256("POOL_INITIALIZER_ROLE"), POOL_INITIALIZER));
        for (uint256 i; i < calls.length; i++) {
            (bool ok, bytes memory ret) = HOOK.staticcall(calls[i]);
            require(ok, "hook getter reverted");
            out = bytes.concat(out, ret);
        }
    }

    function _logHook(string memory label) internal view {
        IL2VolatilePairHook hook = IL2VolatilePairHook(HOOK);
        IL2VolatilePairHook.FeeConfig memory c = hook.feeConfig(ETH_USDC_POOL_ID);
        IL2VolatilePairHook.FeeState memory s = hook.feeState(ETH_USDC_POOL_ID);
        (uint24 sellFee, uint24 buyFee) = hook.getFee(_ethUsdcKey());
        console2.log(string.concat("hook ", label, ": implementation"), _implementation());
        console2.log(
            "  feeConfig restingSpread / backrunCapture / midFadeRate",
            c.restingSpreadE6,
            c.backrunCaptureFractionE6,
            c.midFadeRateE6
        );
        console2.log("  feeConfig maxMidFade / skewRate / maxSkewStep", c.maxMidFadeE6, c.skewRateE6, c.maxSkewStepE6);
        console2.log(
            "  feeConfig maxSkew / backrunThreshold / restoreFraction",
            c.maxSkewE6,
            c.backrunThresholdE6,
            c.restoreFractionE6
        );
        console2.log("  feeConfig restoreThreshold", c.restoreThresholdE6);
        console2.log("  feeState block / askPerm / tempFee", s.blockNumber, s.askPermFeeE6, s.tempFeeE6);
        console2.log("  getFee sell (zeroForOne) / buy (oneForZero)", sellFee, buyFee);
    }

    function _executeProposalAsTimelock() internal {
        vm.recordLogs();
        for (uint256 i; i < onchainTargets.length; i++) {
            address target = onchainTargets[i];
            uint256 value = onchainValues[i];
            bytes memory data = onchainCalldatas[i];
            _cool(target);
            _cool(HOOK);
            _cool(OLD_IMPLEMENTATION);
            _cool(NEW_IMPLEMENTATION);
            _cool(XLAYER_PORTAL);
            vm.prank(TIMELOCK);
            uint256 gasBefore = gasleft();
            (bool ok,) = target.call{ value: value }(data);
            uint256 used = gasBefore - gasleft();
            assertTrue(ok, string.concat("L1 action reverted: ", vm.toString(i)));
            console2.log(string.concat("L1 action ", vm.toString(i), " executed as the Timelock, gas used"), used);
        }
        _captureL1Logs(vm.getRecordedLogs());
    }

    function _captureL1Logs(Vm.Log[] memory logs) internal {
        uint256 upgraded;
        uint256 sent;
        uint256 deposits;
        for (uint256 i; i < logs.length; i++) {
            Vm.Log memory log_ = logs[i];
            if (log_.emitter == HOOK && log_.topics[0] == IL2VolatilePairHook.Upgraded.selector) {
                assertEq(address(uint160(uint256(log_.topics[1]))), NEW_IMPLEMENTATION, "Upgraded event");
                upgraded++;
            } else if (
                log_.emitter == XLAYER_L1_MESSENGER && log_.topics[0] == ICrossDomainMessenger.SentMessage.selector
            ) {
                assertEq(address(uint160(uint256(log_.topics[1]))), XLAYER_CROSS_CHAIN_ACCOUNT, "SentMessage target");
                (address sender, bytes memory message, uint256 messageNonce, uint256 gasLimit) =
                    abi.decode(log_.data, (address, bytes, uint256, uint256));
                assertEq(sender, TIMELOCK, "SentMessage sender");
                assertEq(keccak256(message), keccak256(xlayerMessages[sent]), "SentMessage payload");
                assertEq(gasLimit, OP_MIN_GAS_LIMIT, "SentMessage gas limit");
                sentNonces[sent++] = messageNonce;
            } else if (
                log_.emitter == XLAYER_PORTAL && log_.topics[0] == IL2OptimismPortal.TransactionDeposited.selector
            ) {
                assertEq(address(uint160(uint256(log_.topics[1]))), _aliasedL1Messenger(), "deposit from");
                assertEq(address(uint160(uint256(log_.topics[2]))), L2_MESSENGER, "deposit to");
                assertEq(uint256(log_.topics[3]), 0, "deposit version");
                _storeDeposit(abi.decode(log_.data, (bytes)), deposits++);
            }
        }
        assertEq(upgraded, 1, "one Upgraded event");
        assertEq(sent, 2, "two SentMessage events");
        assertEq(deposits, 2, "two X Layer deposit transactions");
        for (uint256 k; k < 2; k++) {
            _checkDeposit(k);
        }
    }

    function _storeDeposit(bytes memory opaque, uint256 k) internal {
        uint256 mint;
        uint256 value;
        uint64 gasLimit;
        uint8 isCreation;
        assembly {
            mint := mload(add(opaque, 32))
            value := mload(add(opaque, 64))
            gasLimit := shr(192, mload(add(opaque, 96)))
            isCreation := shr(248, mload(add(opaque, 104)))
        }
        assertEq(mint, 0, "deposit mints nothing");
        assertEq(value, 0, "deposit carries no value");
        assertEq(isCreation, 0, "deposit is a call");
        depositGasLimits[k] = gasLimit;
        depositData[k] = _slice(opaque, 73, opaque.length - 73);
    }

    function _checkDeposit(uint256 k) internal view {
        bytes memory data = depositData[k];
        assertEq(_selector(data), IL2CrossDomainMessenger.relayMessage.selector, "deposit calls relayMessage");
        (uint256 nonce, address sender, address target, uint256 value, uint256 minGasLimit, bytes memory message) =
            abi.decode(_args(data), (uint256, address, address, uint256, uint256, bytes));
        assertEq(nonce, sentNonces[k], "relay nonce");
        assertEq(nonce >> 240, 1, "versioned nonce v1");
        assertEq(sender, TIMELOCK, "relay sender");
        assertEq(target, XLAYER_CROSS_CHAIN_ACCOUNT, "relay target");
        assertEq(value, 0, "relay value");
        assertEq(minGasLimit, OP_MIN_GAS_LIMIT, "relay minGasLimit");
        assertEq(keccak256(message), keccak256(xlayerMessages[k]), "relay message");
        assertEq(
            depositGasLimits[k],
            IL2CrossDomainMessenger(XLAYER_L1_MESSENGER).baseGas(message, OP_MIN_GAS_LIMIT),
            "deposit gas limit is baseGas"
        );
        console2.log(string.concat("X Layer deposit ", vm.toString(k + 1), " L2 gas limit"), depositGasLimits[k]);
    }

    /// @dev Results stay in memory because each snapshot revert also rolls back this contract's storage.
    function _swapScenario(string memory label) internal returns (SwapResult[3] memory results) {
        Proposal103EthUsdcSwapper swapper = new Proposal103EthUsdcSwapper(IL2V4PoolManager(POOL_MANAGER));
        vm.deal(address(swapper), LARGE_SELL);
        uint256 t0 = block.timestamp;
        uint256 forkBlock = _mainnetForkBlock();
        vm.roll(forkBlock + 1);
        vm.warp(t0 + 12);
        uint160 openPrice = _sqrtPriceX96();
        SwapResult memory sell = _swap(swapper, true, LARGE_SELL);
        uint256 moveBps = _moveBps(openPrice, _sqrtPriceX96());
        results[0] = _swap(swapper, false, SMALL_BUY);

        uint256 afterMove = vm.snapshotState();
        vm.roll(forkBlock + 2);
        vm.warp(t0 + 24);
        results[1] = _swap(swapper, false, SMALL_BUY);
        vm.revertToState(afterMove);
        vm.roll(forkBlock + 4);
        vm.warp(t0 + 48);
        results[2] = _swap(swapper, false, SMALL_BUY);

        console2.log(label);
        console2.log("  block N: sell 50 ETH, fee pips / price move bps", sell.fee, moveBps);
        console2.log("  block N: buy 1,000 USDC right after the move, fee pips", results[0].fee);
        console2.log("  block N+1: buy 1,000 USDC, fee pips / temp fee pips", results[1].fee, results[1].tempFeeE6);
        console2.log("  block N+3: buy 1,000 USDC, fee pips / temp fee pips", results[2].fee, results[2].tempFeeE6);
    }

    function _compareSwapScenarios(
        SwapResult[3] memory current,
        SwapResult[3] memory upgraded,
        bool cleanStart
    )
        internal
        pure
    {
        SwapResult memory oldNext = current[1];
        SwapResult memory oldLater = current[2];
        SwapResult memory newNext = upgraded[1];
        SwapResult memory newLater = upgraded[2];
        assertTrue(oldNext.newBlockState && newNext.newBlockState, "N+1 buy opens the block");
        assertTrue(oldLater.newBlockState && newLater.newBlockState, "N+3 buy opens the block");
        assertFalse(oldNext.tempOnBid, "a down move puts the temp fee on buys");
        assertGt(oldNext.tempFeeE6, 0, "temp fee after the move");
        assertGt(newNext.tempFeeE6, 0, "gap of 1 block keeps the temp fee");
        assertGt(oldLater.tempFeeE6, 0, "current code charges the temp fee 3 blocks later");
        assertEq(newLater.tempFeeE6, 0, "new code drops the temp fee after 1 block");
        if (!cleanStart) {
            console2.log("the pool starts with an expired temporary fee, so only the N+3 rule is compared");
            return;
        }
        assertEq(upgraded[0].fee, current[0].fee, "in-block backrun fee unchanged");
        assertEq(newNext.tempFeeE6, oldNext.tempFeeE6, "gap of 1 block keeps the same temp fee");
        assertEq(newNext.fee, oldNext.fee, "N+1 fee unchanged");
        assertEq(oldLater.tempFeeE6, oldNext.tempFeeE6, "current code charges the same temp fee 3 blocks later");
        assertEq(oldLater.fee, oldNext.fee, "current code charges the same fee 3 blocks later");
        assertEq(uint256(newLater.fee) + oldLater.tempFeeE6, oldLater.fee, "N+3 fee falls by exactly the temp fee");
        console2.log("temp fee removed for the N+3 buy (pips)", oldLater.tempFeeE6);
    }

    function _swap(
        Proposal103EthUsdcSwapper swapper,
        bool zeroForOne,
        uint256 amountIn
    )
        internal
        returns (SwapResult memory r)
    {
        vm.recordLogs();
        swapper.swapExactIn(_ethUsdcKey(), zeroForOne, amountIn);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i; i < logs.length; i++) {
            if (
                logs[i].emitter == POOL_MANAGER && logs[i].topics[0] == IL2V4PoolManager.Swap.selector
                    && logs[i].topics[1] == ETH_USDC_POOL_ID
            ) {
                (,,,,, r.fee) = abi.decode(logs[i].data, (int128, int128, uint160, uint128, int24, uint24));
                found = true;
            } else if (logs[i].emitter == HOOK && logs[i].topics[0] == IL2VolatilePairHook.FeeStateUpdated.selector) {
                r.newBlockState = true;
                (,,,, r.tempFeeE6, r.tempOnBid) =
                    abi.decode(logs[i].data, (uint40, uint160, uint24, uint24, uint24, bool));
            }
        }
        assertTrue(found, "Swap event");
    }

    function _ethUsdcKey() internal pure returns (IL2V4PoolManager.PoolKey memory) {
        return IL2V4PoolManager.PoolKey({
            currency0: address(0),
            currency1: USDC,
            fee: DYNAMIC_FEE_FLAG,
            tickSpacing: ETH_USDC_TICK_SPACING,
            hooks: HOOK
        });
    }

    function _sqrtPriceX96() internal view returns (uint160) {
        bytes32 slot0 =
            IL2V4PoolManager(POOL_MANAGER).extsload(keccak256(abi.encodePacked(ETH_USDC_POOL_ID, POOLS_SLOT)));
        return uint160(uint256(slot0));
    }

    function _moveBps(uint160 fromPrice, uint160 toPrice) internal pure returns (uint256) {
        uint256 ratio = uint256(toPrice) * 1e9 / fromPrice;
        return (1e18 - ratio * ratio) / 1e14;
    }

    function _implementation() internal view returns (address) {
        return address(uint160(uint256(vm.load(HOOK, _implementationSlot()))));
    }

    // ---------------------------------------------------------------- X Layer

    function _xlayerPreState() internal view {
        console2.log("== X Layer legs at block", block.number);
        assertEq(block.chainid, XLAYER_CHAIN_ID, "X Layer fork");
        assertGt(XLAYER_CROSS_CHAIN_ACCOUNT.code.length, 0, "CrossChainAccount code");
        assertGt(XLAYER_TOKEN_JAR.code.length, 0, "TokenJar code");
        assertGt(XLAYER_RELEASER.code.length, 0, "XLayerReleaser code");
        assertGt(DECAYING_THRESHOLD_SETTER.code.length, 0, "DecayingThresholdSetter code");
        assertGt(AGGLAYER_BRIDGE.code.length, 0, "Agglayer bridge code");

        assertEq(IL2CrossChainAccount(XLAYER_CROSS_CHAIN_ACCOUNT).messenger(), L2_MESSENGER, "CCA messenger");
        assertEq(IL2CrossChainAccount(XLAYER_CROSS_CHAIN_ACCOUNT).l1Owner(), TIMELOCK, "CCA l1Owner");
        assertEq(IL2CrossDomainMessenger(L2_MESSENGER).OTHER_MESSENGER(), XLAYER_L1_MESSENGER, "L2 messenger pair");

        ITokenJar jar = ITokenJar(payable(XLAYER_TOKEN_JAR));
        assertEq(jar.owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "CrossChainAccount owns the TokenJar");
        assertEq(jar.releaser(), XLAYER_OLD_RELEASER, "TokenJar uses the Proposal 95 releaser");
        assertEq(IL2V2Factory(XLAYER_V2_FACTORY).feeTo(), XLAYER_TOKEN_JAR, "v2 fees go to the TokenJar");
        assertEq(IL2V3Factory(XLAYER_V3_FACTORY).owner(), XLAYER_V3_FEE_ADAPTER, "v3 factory owner");
        assertEq(IV3FeeAdapter(XLAYER_V3_FEE_ADAPTER).TOKEN_JAR(), XLAYER_TOKEN_JAR, "v3 fees go to the TokenJar");
        assertEq(IL2V2Factory(XLAYER_V2_FACTORY).feeToSetter(), XLAYER_CROSS_CHAIN_ACCOUNT, "CCA sets the v2 fee");
        assertEq(IV3FeeAdapter(XLAYER_V3_FEE_ADAPTER).owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "CCA owns the v3 adapter");

        IL2XLayerReleaser oldReleaser = IL2XLayerReleaser(XLAYER_OLD_RELEASER);
        assertEq(oldReleaser.owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "old releaser owner");
        assertEq(oldReleaser.threshold(), OLD_RELEASER_THRESHOLD, "old releaser threshold");
        assertEq(oldReleaser.RESOURCE(), XLAYER_OP_UNI, "old releaser takes the OP Stack UNI");
        assertEq(IL2ERC20(XLAYER_OP_UNI).totalSupply(), 0, "no OP Stack UNI exists on X Layer");

        _assertReleaserConfig();
        _assertSetterConfig();

        IL2AgglayerBridge bridge = IL2AgglayerBridge(AGGLAYER_BRIDGE);
        (uint32 originNetwork, address originToken) = bridge.wrappedTokenToTokenInfo(XLAYER_UNI);
        assertEq(originNetwork, AGGLAYER_ETHEREUM_NETWORK, "wrapped UNI comes from Ethereum");
        assertEq(originToken, UNI, "wrapped UNI origin token");
        assertEq(bridge.networkID(), AGGLAYER_XLAYER_NETWORK, "X Layer Agglayer network id");
        assertFalse(bridge.isEmergencyState(), "bridge not in emergency state");
        assertEq(IL2WrappedToken(XLAYER_UNI).bridgeAddress(), AGGLAYER_BRIDGE, "bridge mints wrapped UNI");

        console2.log("  Agglayer UNI supply on X Layer (wei)", IL2ERC20(XLAYER_UNI).totalSupply());
        _logJarHoldings();
    }

    function _assertReleaserConfig() internal view {
        IL2XLayerReleaser releaser = IL2XLayerReleaser(XLAYER_RELEASER);
        assertEq(releaser.owner(), DECAYING_THRESHOLD_SETTER, "setter owns the new releaser");
        assertEq(releaser.thresholdSetter(), XLAYER_CROSS_CHAIN_ACCOUNT, "CCA sets the threshold before start");
        assertEq(releaser.threshold(), START_THRESHOLD, "new releaser threshold before start");
        assertEq(releaser.nonce(), 0, "new releaser unused");
        assertEq(releaser.TOKEN_JAR(), XLAYER_TOKEN_JAR, "new releaser jar");
        assertEq(releaser.RESOURCE(), XLAYER_UNI, "new releaser takes Agglayer UNI");
        assertEq(releaser.RESOURCE_RECIPIENT(), XLAYER_RELEASER, "UNI is held by the releaser before bridging");
        assertEq(releaser.BRIDGE(), AGGLAYER_BRIDGE, "new releaser bridge");
        assertEq(releaser.L1_RESOURCE(), UNI, "new releaser L1 resource");
    }

    function _assertSetterConfig() internal view {
        IL2DecayingThresholdSetter setter = IL2DecayingThresholdSetter(DECAYING_THRESHOLD_SETTER);
        assertEq(setter.RELEASER(), XLAYER_RELEASER, "setter releaser");
        assertEq(setter.GOVERNANCE(), XLAYER_CROSS_CHAIN_ACCOUNT, "setter governance");
        assertEq(setter.START_THRESHOLD(), START_THRESHOLD, "start threshold");
        assertEq(setter.FLOOR_THRESHOLD(), FLOOR_THRESHOLD, "floor threshold");
        assertEq(setter.HALF_LIFE(), HALF_LIFE, "half life");
        assertEq(setter.startTime(), 0, "decay not started");
        assertFalse(setter.controlReturned(), "control not returned");
    }

    function _logJarHoldings() internal view {
        address[] memory lps = _jarLpTokens();
        for (uint256 i; i < lps.length; i++) {
            console2.log("  TokenJar v2 LP balance", lps[i], IL2ERC20(lps[i]).balanceOf(XLAYER_TOKEN_JAR));
        }
        (uint128 usdt0Fees, uint128 wokbFees) = IL2V3Pool(XLAYER_WOKB_USDT0_POOL).protocolFees();
        console2.log("  uncollected v3 protocol fees in WOKB/USDT0 0.05%: USDT0, WOKB", usdt0Fees, wokbFees);
    }

    function _xlayerDeliverInOrder() internal {
        ITokenJar jar = ITokenJar(payable(XLAYER_TOKEN_JAR));
        IL2XLayerReleaser releaser = IL2XLayerReleaser(XLAYER_RELEASER);
        IL2DecayingThresholdSetter setter = IL2DecayingThresholdSetter(DECAYING_THRESHOLD_SETTER);

        _assertForwardIsGuarded(0);
        uint256 innerGas0 = _forwardGas(0);
        (bool delivered0, uint256 relayGas0) = _relay(0);
        assertTrue(delivered0, "message 1 relayed");
        assertEq(jar.releaser(), XLAYER_RELEASER, "TokenJar releaser after message 1");
        assertEq(jar.owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "TokenJar owner unchanged");
        assertEq(releaser.thresholdSetter(), XLAYER_CROSS_CHAIN_ACCOUNT, "message 1 leaves the threshold setter");
        assertEq(setter.startTime(), 0, "message 1 does not start the decay");
        _logGas(0, innerGas0, relayGas0);

        uint256 innerGas1 = _forwardGas(1);
        (bool delivered1, uint256 relayGas1) = _relay(1);
        assertTrue(delivered1, "message 2 relayed");
        assertEq(setter.startTime(), block.timestamp, "decay started");
        assertEq(setter.currentThreshold(), START_THRESHOLD, "threshold starts at 400,000 UNI");
        assertEq(releaser.threshold(), START_THRESHOLD, "releaser threshold after start");
        assertEq(releaser.thresholdSetter(), DECAYING_THRESHOLD_SETTER, "setter is the threshold setter");
        assertEq(releaser.owner(), DECAYING_THRESHOLD_SETTER, "setter still owns the releaser");
        _logGas(1, innerGas1, relayGas1);

        assertEq(jar.releaser(), XLAYER_RELEASER, "TokenJar releaser after message 2");
        assertEq(jar.owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "TokenJar owner after message 2");
        assertEq(IL2V2Factory(XLAYER_V2_FACTORY).feeTo(), XLAYER_TOKEN_JAR, "v2 feeTo unchanged");
        assertEq(IL2V3Factory(XLAYER_V3_FACTORY).owner(), XLAYER_V3_FEE_ADAPTER, "v3 owner unchanged");
        assertEq(IL2V2Factory(XLAYER_V2_FACTORY).feeToSetter(), XLAYER_CROSS_CHAIN_ACCOUNT, "v2 feeToSetter unchanged");
        assertEq(IV3FeeAdapter(XLAYER_V3_FEE_ADAPTER).owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "adapter owner unchanged");
        assertEq(IL2XLayerReleaser(XLAYER_OLD_RELEASER).owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "old releaser untouched");
        assertEq(IL2XLayerReleaser(XLAYER_OLD_RELEASER).threshold(), OLD_RELEASER_THRESHOLD, "old threshold untouched");
        assertEq(releaser.RESOURCE(), XLAYER_UNI, "releaser resource unchanged");
        assertEq(releaser.nonce(), 0, "releaser nonce unchanged");
        console2.log("  both messages relayed in order; decay started at", block.timestamp);
    }

    function _assertForwardIsGuarded(uint256 k) internal {
        bytes memory message = xlayerMessages[k];
        vm.prank(makeAddr("not-the-messenger"));
        (bool ok,) = XLAYER_CROSS_CHAIN_ACCOUNT.call(message);
        assertFalse(ok, "CrossChainAccount rejects callers other than the messenger");
    }

    function _forwardGas(uint256 k) internal returns (uint256 used) {
        uint256 snap = vm.snapshotState();
        bytes memory message = xlayerMessages[k];
        vm.mockCall(
            L2_MESSENGER, abi.encodeCall(IL2CrossDomainMessenger.xDomainMessageSender, ()), abi.encode(TIMELOCK)
        );
        _coolXLayer();
        vm.prank(L2_MESSENGER);
        uint256 gasBefore = gasleft();
        (bool ok,) = XLAYER_CROSS_CHAIN_ACCOUNT.call(message);
        used = gasBefore - gasleft();
        assertTrue(ok, "forward succeeds when the Timelock is the L1 sender");
        vm.clearMockedCalls();
        vm.revertToState(snap);
    }

    function _relay(uint256 k) internal returns (bool delivered, uint256 used) {
        bytes memory data = depositData[k];
        uint256 executionGas = depositGasLimits[k] - _intrinsicGas(data);
        address aliased = _aliasedL1Messenger();
        _coolXLayer();
        vm.prank(aliased, aliased);
        uint256 gasBefore = gasleft();
        (bool ok,) = L2_MESSENGER.call{ gas: executionGas }(data);
        used = gasBefore - gasleft();
        assertTrue(ok, "deposit transaction reverted");
        bytes32 versionedHash = keccak256(data);
        delivered = IL2CrossDomainMessenger(L2_MESSENGER).successfulMessages(versionedHash);
        assertEq(IL2CrossDomainMessenger(L2_MESSENGER).failedMessages(versionedHash), !delivered, "message status");
    }

    function _replay(uint256 k) internal returns (bool delivered) {
        bytes memory data = depositData[k];
        vm.prank(makeAddr("anyone"));
        (bool ok,) = L2_MESSENGER.call(data);
        assertTrue(ok, "replay reverted");
        delivered = IL2CrossDomainMessenger(L2_MESSENGER).successfulMessages(keccak256(data));
    }

    function _logGas(uint256 k, uint256 innerGas, uint256 relayGas) internal view {
        console2.log(
            string.concat("  message ", vm.toString(k + 1), ": forward gas used / minGasLimit"),
            innerGas,
            OP_MIN_GAS_LIMIT
        );
        console2.log(
            string.concat("  message ", vm.toString(k + 1), ": relay gas used / deposit gas limit"),
            relayGas,
            depositGasLimits[k]
        );
        assertLt(innerGas, OP_MIN_GAS_LIMIT, "inner call fits the minGasLimit");
        assertLt(relayGas, depositGasLimits[k], "relay fits the deposit gas limit");
    }

    function _xlayerReleaseAtStart() internal {
        console2.log("-- release right after start, collecting WOKB/USDT0 v3 fees first");
        _simulateRelease("start", START_THRESHOLD, true);
    }

    function _xlayerDecaySchedule() internal {
        console2.log("-- decay schedule (threshold in UNI every 2 days, poked each time)");
        IL2DecayingThresholdSetter setter = IL2DecayingThresholdSetter(DECAYING_THRESHOLD_SETTER);
        IL2XLayerReleaser releaser = IL2XLayerReleaser(XLAYER_RELEASER);
        uint256 start = setter.startTime();
        for (uint256 day; day <= 14; day += 2) {
            vm.warp(start + day * 1 days);
            uint256 expected = START_THRESHOLD >> (day / 2);
            assertEq(setter.currentThreshold(), expected, "threshold halves every 2 days");
            vm.prank(makeAddr("anyone"));
            setter.poke();
            assertEq(releaser.threshold(), expected, "poke writes the threshold");
            assertEq(releaser.owner(), DECAYING_THRESHOLD_SETTER, "setter keeps ownership during the decay");
            assertEq(releaser.thresholdSetter(), DECAYING_THRESHOLD_SETTER, "setter keeps the role during the decay");
            console2.log("  day / threshold UNI", day, expected / 1e18);
        }

        uint256 top = START_THRESHOLD >> 7;
        uint256 floorElapsed = 7 * HALF_LIFE + ((top - FLOOR_THRESHOLD) * 2 * HALF_LIFE + top - 1) / top;
        vm.warp(start + floorElapsed - 1);
        assertGt(setter.currentThreshold(), FLOOR_THRESHOLD, "above the floor one second earlier");
        vm.warp(start + floorElapsed);
        assertEq(setter.currentThreshold(), FLOOR_THRESHOLD, "floor reached");
        assertEq(releaser.owner(), DECAYING_THRESHOLD_SETTER, "control stays with the setter until poked");
        console2.log("  floor of 2,000 UNI reached after seconds", floorElapsed);

        vm.warp(start + 16 days);
        vm.prank(makeAddr("anyone"));
        setter.poke();
        assertTrue(setter.controlReturned(), "control returned");
        assertEq(releaser.owner(), XLAYER_CROSS_CHAIN_ACCOUNT, "CCA owns the releaser again");
        assertEq(releaser.thresholdSetter(), XLAYER_CROSS_CHAIN_ACCOUNT, "CCA sets the threshold again");
        assertEq(releaser.threshold(), FLOOR_THRESHOLD, "threshold left at 2,000 UNI");
        console2.log("  day 16: a permissionless poke() returned owner and thresholdSetter to the CCA");

        (bool ok, bytes memory err) =
            DECAYING_THRESHOLD_SETTER.call(abi.encodeCall(IL2DecayingThresholdSetter.poke, ()));
        assertFalse(ok, "poke after return reverts");
        assertEq(bytes4(err), IL2DecayingThresholdSetter.ControlAlreadyReturned.selector, "ControlAlreadyReturned");
        vm.prank(XLAYER_CROSS_CHAIN_ACCOUNT);
        releaser.setThreshold(FLOOR_THRESHOLD);

        console2.log("-- release at the floor after control returned");
        _simulateRelease("floor", FLOOR_THRESHOLD, false);
    }

    function _simulateRelease(string memory label, uint256 expectedThreshold, bool collectV3Fees) internal {
        IL2XLayerReleaser releaser = IL2XLayerReleaser(XLAYER_RELEASER);
        address searcher = makeAddr(string.concat("searcher-", label));
        address recipient = makeAddr(string.concat("recipient-", label));
        uint256 threshold = releaser.threshold();
        assertEq(threshold, expectedThreshold, "threshold charged");

        address[] memory assets = _releaseAssets(collectV3Fees, searcher);
        uint256[] memory jarBefore = _balances(assets, XLAYER_TOKEN_JAR);
        uint256[] memory recipientBefore = _balances(assets, recipient);

        vm.prank(AGGLAYER_BRIDGE);
        IL2WrappedToken(XLAYER_UNI).mint(searcher, threshold);
        vm.prank(searcher);
        IL2ERC20(XLAYER_UNI).approve(XLAYER_RELEASER, threshold);
        releaseSupplyBefore = IL2ERC20(XLAYER_UNI).totalSupply();
        releaseDepositCountBefore = IL2AgglayerBridge(AGGLAYER_BRIDGE).depositCount();
        uint256 nonce = releaser.nonce();

        vm.recordLogs();
        vm.prank(searcher);
        releaser.release(nonce, assets, recipient);
        _assertBurnLeaf(_bridgeLeaf(vm.getRecordedLogs()), threshold);

        assertEq(releaser.nonce(), nonce + 1, "nonce advanced");
        assertEq(IL2ERC20(XLAYER_UNI).balanceOf(searcher), 0, "searcher paid the threshold");
        assertEq(IL2ERC20(XLAYER_UNI).balanceOf(XLAYER_RELEASER), 0, "releaser keeps no UNI");
        assertEq(IL2ERC20(XLAYER_UNI).totalSupply(), releaseSupplyBefore - threshold, "wrapped UNI burned on X Layer");
        _assertAssetsMoved(assets, jarBefore, recipientBefore, recipient);
    }

    function _releaseAssets(bool collectV3Fees, address caller) internal returns (address[] memory assets) {
        address[] memory lps = _jarLpTokens();
        uint256 extra = collectV3Fees ? 2 : 0;
        assets = new address[](lps.length + extra);
        if (collectV3Fees) {
            IV3FeeAdapter.CollectParams[] memory params = new IV3FeeAdapter.CollectParams[](1);
            params[0] = IV3FeeAdapter.CollectParams({
                pool: XLAYER_WOKB_USDT0_POOL, amount0Requested: type(uint128).max, amount1Requested: type(uint128).max
            });
            vm.prank(caller);
            IV3FeeAdapter.Collected[] memory got = IV3FeeAdapter(XLAYER_V3_FEE_ADAPTER).collect(params);
            assertGt(got[0].amount0Collected, 0, "USDT0 fees collected into the jar");
            assertGt(got[0].amount1Collected, 0, "WOKB fees collected into the jar");
            console2.log(
                "  permissionless v3 collect into the jar: USDT0, WOKB",
                got[0].amount0Collected,
                got[0].amount1Collected
            );
            assets[0] = XLAYER_USDT0;
            assets[1] = XLAYER_WOKB;
        }
        for (uint256 i; i < lps.length; i++) {
            assets[extra + i] = lps[i];
        }
    }

    function _bridgeLeaf(Vm.Log[] memory logs) internal pure returns (BridgeLeaf memory leaf) {
        uint256 found;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == AGGLAYER_BRIDGE && logs[i].topics[0] == IL2AgglayerBridge.BridgeEvent.selector) {
                bytes memory data = logs[i].data;
                leaf.leafType = uint8(_word(data, 0));
                leaf.originNetwork = uint32(_word(data, 1));
                leaf.originAddress = address(uint160(_word(data, 2)));
                leaf.destinationNetwork = uint32(_word(data, 3));
                leaf.destinationAddress = address(uint160(_word(data, 4)));
                leaf.amount = _word(data, 5);
                leaf.depositCount = uint32(_word(data, 7));
                found++;
            }
        }
        require(found == 1, "exactly one BridgeEvent");
    }

    function _assertBurnLeaf(BridgeLeaf memory leaf, uint256 threshold) internal view {
        assertEq(leaf.leafType, AGGLAYER_ASSET_LEAF, "asset leaf");
        assertEq(leaf.originNetwork, AGGLAYER_ETHEREUM_NETWORK, "origin network is Ethereum");
        assertEq(leaf.originAddress, UNI, "origin token is Ethereum UNI");
        assertEq(leaf.destinationNetwork, AGGLAYER_ETHEREUM_NETWORK, "destination network is Ethereum");
        assertEq(leaf.destinationAddress, BURN_ADDRESS, "destination is 0xdead");
        assertEq(leaf.amount, threshold, "bridged amount is the threshold");
        assertEq(leaf.depositCount, releaseDepositCountBefore, "leaf index");
        assertEq(IL2AgglayerBridge(AGGLAYER_BRIDGE).depositCount(), releaseDepositCountBefore + 1, "one new leaf");
        console2.log(
            "  BridgeEvent: destinationNetwork / amount UNI / depositCount",
            leaf.destinationNetwork,
            leaf.amount / 1e18,
            leaf.depositCount
        );
        console2.log("  BridgeEvent: destinationAddress / originAddress", leaf.destinationAddress, leaf.originAddress);
    }

    function _assertAssetsMoved(
        address[] memory assets,
        uint256[] memory jarBefore,
        uint256[] memory recipientBefore,
        address recipient
    )
        internal
        view
    {
        for (uint256 i; i < assets.length; i++) {
            assertGt(jarBefore[i], 0, "released asset was held by the jar");
            assertEq(IL2ERC20(assets[i]).balanceOf(XLAYER_TOKEN_JAR), 0, "jar emptied of the asset");
            assertEq(
                IL2ERC20(assets[i]).balanceOf(recipient) - recipientBefore[i], jarBefore[i], "recipient got the asset"
            );
            console2.log("  released to recipient", assets[i], jarBefore[i]);
        }
    }

    function _xlayerOutOfOrder() internal {
        console2.log("-- order dependency: message 2 relayed before message 1");
        IL2DecayingThresholdSetter setter = IL2DecayingThresholdSetter(DECAYING_THRESHOLD_SETTER);

        uint256 snap = vm.snapshotState();
        vm.mockCall(
            L2_MESSENGER, abi.encodeCall(IL2CrossDomainMessenger.xDomainMessageSender, ()), abi.encode(TIMELOCK)
        );
        vm.prank(L2_MESSENGER);
        (bool ok, bytes memory err) = XLAYER_CROSS_CHAIN_ACCOUNT.call(xlayerMessages[1]);
        assertFalse(ok, "start() before setReleaser reverts");
        assertTrue(
            _contains(err, abi.encodePacked(IL2DecayingThresholdSetter.ReleaserNotActive.selector)),
            "reverts with ReleaserNotActive"
        );
        vm.clearMockedCalls();
        vm.revertToState(snap);

        (bool delivered1,) = _relay(1);
        assertFalse(delivered1, "message 2 fails first");
        assertTrue(IL2CrossDomainMessenger(L2_MESSENGER).failedMessages(keccak256(depositData[1])), "marked failed");
        assertEq(setter.startTime(), 0, "decay not started");
        assertEq(
            IL2XLayerReleaser(XLAYER_RELEASER).thresholdSetter(), XLAYER_CROSS_CHAIN_ACCOUNT, "setter role untouched"
        );

        (bool delivered0,) = _relay(0);
        assertTrue(delivered0, "message 1 still succeeds");
        assertEq(ITokenJar(payable(XLAYER_TOKEN_JAR)).releaser(), XLAYER_RELEASER, "releaser switched");
        assertEq(IL2XLayerReleaser(XLAYER_RELEASER).threshold(), START_THRESHOLD, "threshold stays at 400,000 UNI");

        assertTrue(_replay(1), "anyone can replay message 2 afterwards");
        assertEq(setter.startTime(), block.timestamp, "decay starts on replay");
        assertEq(IL2XLayerReleaser(XLAYER_RELEASER).thresholdSetter(), DECAYING_THRESHOLD_SETTER, "role after replay");
        console2.log("  message 2 first: FailedRelayedMessage (ReleaserNotActive); replay after message 1 succeeds");
    }

    function _xlayerThirdPartiesBetweenMessages() internal {
        console2.log("-- third parties act between message 1 and message 2");
        IL2DecayingThresholdSetter setter = IL2DecayingThresholdSetter(DECAYING_THRESHOLD_SETTER);
        IL2XLayerReleaser releaser = IL2XLayerReleaser(XLAYER_RELEASER);
        (bool delivered0,) = _relay(0);
        assertTrue(delivered0, "message 1 relayed");

        address outsider = makeAddr("outsider");
        vm.startPrank(outsider);
        (bool ok, bytes memory err) =
            DECAYING_THRESHOLD_SETTER.call(abi.encodeCall(IL2DecayingThresholdSetter.start, ()));
        assertFalse(ok, "start() by a third party reverts");
        assertEq(bytes4(err), IL2DecayingThresholdSetter.Unauthorized.selector, "start() is governance only");
        (ok, err) = DECAYING_THRESHOLD_SETTER.call(abi.encodeCall(IL2DecayingThresholdSetter.poke, ()));
        assertFalse(ok, "poke() before start reverts");
        assertEq(bytes4(err), IL2DecayingThresholdSetter.NotStarted.selector, "poke() needs start()");
        (ok,) = XLAYER_RELEASER.call(abi.encodeCall(IL2XLayerReleaser.setThreshold, (FLOOR_THRESHOLD)));
        assertFalse(ok, "setThreshold by a third party reverts");
        (ok,) = XLAYER_RELEASER.call(abi.encodeCall(IL2XLayerReleaser.setThresholdSetter, (outsider)));
        assertFalse(ok, "setThresholdSetter by a third party reverts");
        (ok,) = XLAYER_RELEASER.call(abi.encodeCall(IL2XLayerReleaser.transferOwnership, (outsider)));
        assertFalse(ok, "transferOwnership by a third party reverts");
        vm.stopPrank();
        console2.log("  start(), poke(), setThreshold, setThresholdSetter, transferOwnership by a third party revert");

        _simulateRelease("between", START_THRESHOLD, false);
        (bool delivered1,) = _relay(1);
        assertTrue(delivered1, "message 2 still relayed after a third-party release");
        assertEq(setter.startTime(), block.timestamp, "decay started");
        assertEq(releaser.threshold(), START_THRESHOLD, "threshold starts at 400,000 UNI");
        assertEq(releaser.thresholdSetter(), DECAYING_THRESHOLD_SETTER, "setter took the threshold role");
        console2.log("  a 400,000 UNI release before message 2 does not block start()");

        vm.prank(XLAYER_CROSS_CHAIN_ACCOUNT);
        ITokenJar(payable(XLAYER_TOKEN_JAR)).setReleaser(XLAYER_OLD_RELEASER);
        assertEq(
            ITokenJar(payable(XLAYER_TOKEN_JAR)).releaser(), XLAYER_OLD_RELEASER, "governance can swap the releaser"
        );
        console2.log("  during the decay the CrossChainAccount can still point the TokenJar at another releaser");
    }

    function _jarLpTokens() internal pure returns (address[] memory lps) {
        lps = new address[](8);
        lps[0] = 0x04E95AC8f3012BEB139A57293F0087Ef3D47a05C;
        lps[1] = 0xd9ab80532C60a4aAf7cc5cee120F42988622Bb8a;
        lps[2] = 0x0A4758E480Fe7fCA68B7EA5A3B91355699098742;
        lps[3] = 0x4f7385f86eF2A05584A10B47837692ce6a5cb235;
        lps[4] = 0xb03DF136758B36251d09666C3790A431323CCEA2;
        lps[5] = 0x339D2855AEd666BA790fE99600c4284E5F16069c;
        lps[6] = 0x90795222b98C45Ba02Ec4e5183B446a559b92636;
        lps[7] = 0x185c0fB3Ea4661B3096ec3564f970c6Da42C508c;
    }

    // ---------------------------------------------------------------- helpers

    function _balances(address[] memory tokens, address account) internal view returns (uint256[] memory out) {
        out = new uint256[](tokens.length);
        for (uint256 i; i < tokens.length; i++) {
            out[i] = IL2ERC20(tokens[i]).balanceOf(account);
        }
    }

    /// @dev Gas is measured inside one script transaction, so accounts read earlier are marked cold again first.
    function _coolXLayer() internal {
        _cool(L2_MESSENGER);
        _cool(address(uint160(uint256(vm.load(L2_MESSENGER, _implementationSlot())))));
        _cool(XLAYER_CROSS_CHAIN_ACCOUNT);
        _cool(XLAYER_TOKEN_JAR);
        _cool(XLAYER_RELEASER);
        _cool(DECAYING_THRESHOLD_SETTER);
    }

    function _cool(address account) internal {
        vm.cool(account);
    }

    function _implementationSlot() internal pure returns (bytes32) {
        return bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
    }

    function _aliasedL1Messenger() internal pure returns (address) {
        unchecked {
            return address(uint160(XLAYER_L1_MESSENGER) + L1_TO_L2_ALIAS_OFFSET);
        }
    }

    function _intrinsicGas(bytes memory data) internal pure returns (uint256 gas) {
        gas = 21_000;
        for (uint256 i; i < data.length; i++) {
            gas += data[i] == 0 ? 4 : 16;
        }
    }

    function _word(bytes memory data, uint256 index) internal pure returns (uint256 word) {
        require(data.length >= (index + 1) * 32, "short data");
        assembly {
            word := mload(add(add(data, 32), mul(index, 32)))
        }
    }

    function _selector(bytes memory data) internal pure returns (bytes4 sel) {
        require(data.length >= 4, "short calldata");
        assembly {
            sel := mload(add(data, 32))
        }
    }

    function _args(bytes memory data) internal pure returns (bytes memory) {
        return _slice(data, 4, data.length - 4);
    }

    function _slice(bytes memory data, uint256 start, uint256 length) internal pure returns (bytes memory out) {
        out = new bytes(length);
        for (uint256 i; i < length; i++) {
            out[i] = data[start + i];
        }
    }

    function _contains(bytes memory haystack, bytes memory needle) internal pure returns (bool) {
        if (needle.length > haystack.length) return false;
        for (uint256 i; i <= haystack.length - needle.length; i++) {
            bool matched = true;
            for (uint256 j; j < needle.length; j++) {
                if (haystack[i + j] != needle[j]) {
                    matched = false;
                    break;
                }
            }
            if (matched) return true;
        }
        return false;
    }
}
