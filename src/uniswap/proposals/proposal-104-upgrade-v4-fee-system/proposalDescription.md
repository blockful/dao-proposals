# Upgrade the v4 Protocol Fee System

*This proposal is part of the protocol fee rollout, following proposals [#93](https://vote.uniswapfoundation.org/proposals/93), [#94](https://vote.uniswapfoundation.org/proposals/94), [#95](https://vote.uniswapfoundation.org/proposals/95), [#96](https://vote.uniswapfoundation.org/proposals/96), [#99](https://vote.uniswapfoundation.org/proposals/99), [#100](https://vote.uniswapfoundation.org/proposals/100), and [#102](https://vote.uniswapfoundation.org/proposals/102). It uses the expedited governance process [approved](https://gov.uniswap.org/t/unification-proposal/25881#p-57882-protocol-fee-rollout-4) in UNIfication, where fee parameter update proposals can bypass the RFC stage and go directly to a five-day Snapshot followed by an onchain vote.*

v4 protocol fees went live in July, and v4 now accounts for roughly half of Uniswap volume. Much of that growth comes from hooks, which let builders launch new pools with custom behavior. Hooks are very diverse: some use static LP fees, some use dynamic fees, and some use custom accounting to govern swap behavior.

The initial protocol fee controller for V4 doesn't have the expressivity required to deal with all the different types of hooks popping up in the ecosystem. This proposal upgrades the v4 fee logic so governance can set fees for any hook through flexible and reusable rules. The upgraded logic also gives hooks a direct way to opt into the protocol fee themselves and set appropriate fees for their pools.

Specifically, this proposal:

* Replaces the `V4FeePolicy` of the `V4FeeAdapter` on all eight chains where v4 protocol fees are live
* Keeps fee levels unchanged. Most pools currently paying the v4 protocol fee will have their fees unchanged. Pools using outdated Uniswap Labs aggregator hooks will no longer pay fees, pools using an earlier version of the Uniswap Labs aggregator hooks will have their fees brought in line with other aggregator hooks (10bp for volatile pairs and 3bp for stable pairs, up from 4bp and 1.2bp for most of them), and aggregator pools for same-asset pairs will decrease to the stable pair fee.
* Opts in pools using Uniswap Labs-owned hooks, and does not enable new fees on pools using third-party hooks

Note there is a companion proposal to activate v4 protocol fees under this same framework on Celo, Soneium, X Layer, World Chain, and Zora.

## Implementation Details

The upgraded policy removes families in favor of **hook rulesets**: contracts that return a protocol fee for a given pool through a shared `getProtocolFee(PoolKey)` interface. Governance assigns rulesets, and the adapter resolves each pool's fee by checking the following in order:

1. **Pool override.** If governance has set a fee for the specific pool, that fee applies.
2. **Hookless pool.** If the pool has no hook, the ruleset registered for hookless pools applies. If none is set, the global default fee applies.
3. **Governance-assigned Ruleset.** If governance has assigned a ruleset to the pool's hook, that ruleset applies.
4. **Hooked static fee pool.** If the pool has a hook but uses a static LP fee without custom accounting, the ruleset registered for hooked static fee pools applies. If none is set, resolution continues.
5. **Hook opt-in.** If the hook declares support for the ruleset interface (ERC165) and implements `getProtocolFee(PoolKey)`, that value applies. If the hook doesn't declare it, resolution continues.
6. **Global default.** Otherwise, the global default set by governance applies. The global default is set to 0 in this proposal.

If a ruleset or opted-in hook reverts, the fee update for that pool fails and the pool keeps its current protocol fee.

**Hook opt-in.** Hooks do not register with the fee controller directly; instead, any hook can opt into the protocol fee by implementing `getProtocolFee(PoolKey)` and declaring support for the ruleset interface (ERC165). The simplest path for most hooks is to compute an effective LP fee and pass it to the hookless fee curve, which the hookless ruleset exposes for this purpose. Hooks that look up the hookless ruleset through the adapter automatically follow any future change governance makes to it.

**Governance-published rulesets.** Governance can publish a shared fee ruleset for a type of hook. Any hook of that type can opt in by pointing to its reserved key, and when governance updates the ruleset, every hook using it updates automatically. Aggregator hooks will be the first to use this. Governance owns the aggregator ruleset and can add or remove currencies from its stable pairs; its fee levels are fixed at deployment. StablePair and VolatilePair hooks have their own rulesets, which this proposal assigns to each hook directly.

**Batching.** Hook-to-ruleset assignments and fee pushes accept multiple hooks or pools in one call.

**Unchanged.** Permissionless fee pushing, TokenJar functions, ownership and other existing fee controller mechanics remain as they are today.

### For Hook Developers

Hooks opt into the protocol fee by implementing `getProtocolFee(PoolKey)`, which returns the protocol fee for that pool, and declaring support for the ruleset interface (ERC165). Hooks do not need to register with the fee adapter. There are three ways to implement it:

1. **Use the hookless fee curve.** Compute your pool's effective LP fee and pass it to the hookless ruleset's curve function. For hooks that charge an extra fee through custom accounting, the effective LP fee is the static LP fee plus that extra amount. Look up the hookless ruleset through the fee adapter rather than hardcoding its address, so your hook follows any future change governance makes to the curve.
2. **Use a governance-published ruleset.** Look up the ruleset registered under your hook type's reserved key (for example, the aggregator key) and forward the call to it. If governance later changes that ruleset, your hook picks up the change with no action on your part.
3. **Return your own value.** Return any fee directly, including 0. A hook that returns 0 has opted in at a zero fee, but Governance can override this via assignment if it chooses.

If `getProtocolFee(PoolKey)` reverts, the fee update for that pool fails and the pool keeps its current protocol fee. Governance can also set a fee for any pool, or assign a ruleset to any hook, directly through a vote. Either one takes priority over the hook's own value.

### Initial Configuration

| Pool category | Configuration at activation |
|----|----|
| Hookless pools | Static fee curve from the [v4 activation temp check](https://gov.uniswap.org/t/temp-check-activate-v4-protocol-fees/26162), registered as the hookless ruleset |
| Aggregator hook pools | Aggregator ruleset at current levels: 10bp for volatile pairs and 3bp for select stable pairs; on Base, 3bp and 1bp respectively |
| StablePair and VolatilePair hooks | Governance-assigned StablePair and VolatilePair hook rulesets, which charge each pool the fee of the equivalent hookless pool |
| Uniswap liquidity-launcher hooks | Static fee curve, assigned to each hook |
| Hooks currently on the hookless (i.e., static fee) curve | Static fee curve, assigned to each hook, with no fee change |
| Other hooked static fee pools | No ruleset set |
| Pools using third-party hooks | No fee unless the hook opts in |
| Global default | 0 |

## Proposal Spec

**Pre-proposal** (to be completed by Uniswap Labs prior to the onchain vote)

* Deploy the upgraded `V4FeePolicy` and its ruleset contracts on Ethereum, Arbitrum, Base, OP Mainnet, BNB Chain, Polygon, Robinhood Chain, and Arc
* Configure each deployment as described in Initial Configuration above, with ownership verified against the governance-owned executor on each chain

The deployed addresses are listed under Relevant Addresses below.

**In this proposal** (executed if the vote passes)

The proposal executes eight actions, one per chain, each delivered through that chain's existing governance path:

```solidity
// Ethereum (Timelock)
V4_FEE_ADAPTER.setPolicy(NEW_V4_FEE_POLICY)

// Arbitrum, Robinhood Chain (retryable ticket to the aliased Timelock)
INBOX.createRetryableTicket(...) encoding
  V4_FEE_ADAPTER.setPolicy(NEW_V4_FEE_POLICY)

// Base, OP Mainnet (L1CrossDomainMessenger to CrossChainAccount)
L1_CROSS_DOMAIN_MESSENGER.sendMessage(CROSS_CHAIN_ACCOUNT, ...) encoding
  V4_FEE_ADAPTER.setPolicy(NEW_V4_FEE_POLICY)

// BNB Chain, Arc (Wormhole)
WORMHOLE_SENDER.sendMessage(targets, values, datas, UNISWAP_WORMHOLE_RECEIVER, WORMHOLE_CHAIN_ID) encoding
  V4_FEE_ADAPTER.setPolicy(NEW_V4_FEE_POLICY)

// Polygon (FxRoot)
POLYGON_FX_ROOT.sendMessageToChild(ETHEREUM_PROXY, abi.encode(targets, datas, values)) encoding
  V4_FEE_ADAPTER.setPolicy(NEW_V4_FEE_POLICY)

```

Once executed, the new policy's fees are pushed to active pools through the permissionless batch update.

**RELEVANT ADDRESSES:**

| Name | Network | Address | Description |
|----|----|----|----|
| V4_POOL_MANAGER | Ethereum | [0x000000000004444c5dc75cB358380D2e3dE08A90](https://etherscan.io/address/0x000000000004444c5dc75cB358380D2e3dE08A90) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | Arbitrum | [0x360e68faccca8ca495c1b759fd9eee466db9fb32](https://arbiscan.io/address/0x360e68faccca8ca495c1b759fd9eee466db9fb32) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | Base | [0x498581ff718922c3f8e6a244956af099b2652b2b](https://basescan.org/address/0x498581ff718922c3f8e6a244956af099b2652b2b) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | OP Mainnet | [0x9a13f98cb987694c9f086b1f5eb990eea8264ec3](https://optimistic.etherscan.io/address/0x9a13f98cb987694c9f086b1f5eb990eea8264ec3) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | BNB Chain | [0x28e2ea090877bf75740558f6bfb36a5ffee9e9df](https://bscscan.com/address/0x28e2ea090877bf75740558f6bfb36a5ffee9e9df) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | Polygon | [0x67366782805870060151383f4bbff9dab53e5cd6](https://polygonscan.com/address/0x67366782805870060151383f4bbff9dab53e5cd6) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | Robinhood Chain | [0x8366a39cc670b4001a1121b8f6a443a643e40951](https://robinhoodchain.blockscout.com/address/0x8366a39cc670b4001a1121b8f6a443a643e40951) | Uniswap V4 Pool Manager |
| V4_POOL_MANAGER | Arc | [0x8366a39CC670B4001A1121B8F6A443A643e40951](https://explorer.arc.io/address/0x8366a39CC670B4001A1121B8F6A443A643e40951) | Uniswap V4 Pool Manager |
| V4_FEE_ADAPTER | Ethereum | [0x89A5D5bF00a27D55c02951E49078a5C5771051dB](https://etherscan.io/address/0x89A5D5bF00a27D55c02951E49078a5C5771051dB) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | Arbitrum | [0x6b3C04567CC62fc5D6AB8D50f1bc1Dee161eb2Cc](https://arbiscan.io/address/0x6b3C04567CC62fc5D6AB8D50f1bc1Dee161eb2Cc) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | Base | [0xc53DD825dedBE7814562528A1A30e8e5BCbB4b55](https://basescan.org/address/0xc53DD825dedBE7814562528A1A30e8e5BCbB4b55) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | OP Mainnet | [0xd85393784234fB2ee4f077867A8B78E1aD4cE56B](https://optimistic.etherscan.io/address/0xd85393784234fB2ee4f077867A8B78E1aD4cE56B) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | BNB Chain | [0x66276D2e80784180E4B9b859e4327b9C5646B87c](https://bscscan.com/address/0x66276D2e80784180E4B9b859e4327b9C5646B87c) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | Polygon | [0x59e84309Afa65F084F9c03668583d231afB12cc6](https://polygonscan.com/address/0x59e84309Afa65F084F9c03668583d231afB12cc6) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | Robinhood Chain | [0x6d0009504D129CF5002Dba61D9Ae8575AA79314c](https://robinhoodchain.blockscout.com/address/0x6d0009504D129CF5002Dba61D9Ae8575AA79314c) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| V4_FEE_ADAPTER | Arc | [0x2f2bd3F43880b9644211f16d861b0672aaB23782](https://explorer.arc.io/address/0x2f2bd3F43880b9644211f16d861b0672aaB23782) | Existing Uniswap V4 Fee Adapter (protocol fee controller) |
| NEW_V4_FEE_POLICY | Ethereum | [0xbCe71080bAf207918941f8fE1a50CB43A1F00AcB](https://etherscan.io/address/0xbCe71080bAf207918941f8fE1a50CB43A1F00AcB) | Upgraded Uniswap V4 Fee policy |
| NEW_V4_FEE_POLICY | Arbitrum, Base, OP Mainnet, BNB Chain, Polygon, Robinhood Chain, Arc | 0xEDC9e34066CbeA0CE9876f7E96E341aB6565Be91 | Upgraded Uniswap V4 Fee policy |
| HOOKLESS_RULESET | Ethereum | [0x6d01c9682925CfffC483872F27135Bfcec839f68](https://etherscan.io/address/0x6d01c9682925CfffC483872F27135Bfcec839f68) | Static fee curve ruleset |
| HOOKLESS_RULESET | Arbitrum, Base, OP Mainnet, BNB Chain, Polygon, Robinhood Chain, Arc | 0x69580532C07D3229881B9A5c61fceE9F961f03F2 | Static fee curve ruleset |
| AGGREGATOR_RULESET | Ethereum | [0xeaa9e5a405F65C49A19bE5C2B02A3Eb2a0E63A13](https://etherscan.io/address/0xeaa9e5a405F65C49A19bE5C2B02A3Eb2a0E63A13) | Aggregator hook ruleset |
| AGGREGATOR_RULESET | Arbitrum, Base, OP Mainnet, BNB Chain, Polygon, Robinhood Chain, Arc | 0xbcab543AECEF93f88171b9C8B36f8E963fb702a0 | Aggregator hook ruleset |
| STABLE_PAIR_HOOK_RULESET | Ethereum | [0xa7dCAf684a8E283FADC00dF49edDa8ceaE4814d1](https://etherscan.io/address/0xa7dCAf684a8E283FADC00dF49edDa8ceaE4814d1) | StablePair hook ruleset |
| STABLE_PAIR_HOOK_RULESET | Arbitrum, Base, OP Mainnet, BNB Chain, Polygon, Robinhood Chain, Arc | 0xc072f9960D846BF738784A7386FB32B7addAe009 | StablePair hook ruleset |
| VOLATILE_PAIR_HOOK_RULESET | Ethereum | [0x301948233C327B910d73DFa2fEefeB5200ff4B9e](https://etherscan.io/address/0x301948233C327B910d73DFa2fEefeB5200ff4B9e) | VolatilePair hook ruleset |
| VOLATILE_PAIR_HOOK_RULESET | Arbitrum, Base, OP Mainnet, BNB Chain, Polygon, Robinhood Chain, Arc | 0x4cc891ae83917C685d0A3FD5626446A7Ef8E8308 | VolatilePair hook ruleset |