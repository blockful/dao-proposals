// SPDX-License-Identifier: MIT
pragma solidity >=0.8.25 <0.9.0;

import { IERC20 } from "@contracts/utils/interfaces/IERC20.sol";

import { ENS_Governance } from "@ens/ens.t.sol";
import { ENSConstants } from "@ens/Constants.sol";
import { IENSRegistryWithFallback } from "@ens/interfaces/IENSRegistryWithFallback.sol";
import { IEthTLDResolver } from "@ens/interfaces/IEthTLDResolver.sol";
import { ISafe } from "@ens/interfaces/ISafe.sol";

contract Proposal_ENS_EP_Idle_Eth_To_Endowment_Test is ENS_Governance {
    IERC20 constant USDC = IERC20(ENSConstants.USDC);
    ISafe constant endowment = ISafe(ENSConstants.ENDOWMENT_SAFE);
    address constant endowmentTimelock = 0x0bcC3dA6aD796F59288C0961602675E88A2B406C;

    uint256 constant ethTransfer = 4450 ether;
    uint256 constant timelockEthAtFork = 4_499_789_408_485_555_923_108;
    uint256 constant timelockEthLeft = 49_789_408_485_555_923_108;

    uint256 timelockEthBefore;
    uint256 endowmentEthBefore;
    uint256 timelockUsdcBefore;

    function _selectFork() public override {
        vm.createSelectFork({ blockNumber: 26_567_518, urlOrAlias: "mainnet" });
    }

    function _beforeProposal() public override {
        bytes32 node = namehash(bytes("endowment.ensdao.eth"));
        address resolver = IENSRegistryWithFallback(ENSConstants.ENS_REGISTRY).resolver(node);
        assertEq(IEthTLDResolver(resolver).addr(node), address(endowment));

        address[] memory owners = endowment.getOwners();
        assertEq(owners.length, 1);
        assertEq(owners[0], endowmentTimelock);
        assertEq(endowment.getThreshold(), 1);

        assertNotEq(vm.indexOf(description, vm.toString(address(endowment))), type(uint256).max);
        assertNotEq(vm.indexOf(description, vm.toString(ethTransfer)), type(uint256).max);
        assertNotEq(vm.indexOf(description, "| Calldata | `0x` |"), type(uint256).max);

        timelockEthBefore = address(timelock).balance;
        endowmentEthBefore = address(endowment).balance;
        timelockUsdcBefore = USDC.balanceOf(address(timelock));

        assertEq(timelockEthBefore, timelockEthAtFork);
        assertGe(timelockEthBefore, ethTransfer);
    }

    function _generateCallData()
        public
        override
        returns (address[] memory, uint256[] memory, string[] memory, bytes[] memory, string memory)
    {
        targets = new address[](1);
        values = new uint256[](1);
        calldatas = new bytes[](1);
        signatures = new string[](1);

        targets[0] = address(endowment);
        values[0] = ethTransfer;
        calldatas[0] = "";

        description = getDescriptionFromMarkdown();

        return (targets, values, signatures, calldatas, description);
    }

    function _afterExecution() public override {
        assertEq(address(timelock).balance, timelockEthBefore - ethTransfer);
        assertEq(address(timelock).balance, timelockEthLeft);
        assertEq(address(endowment).balance, endowmentEthBefore + ethTransfer);
        assertEq(USDC.balanceOf(address(timelock)), timelockUsdcBefore);

        address[] memory owners = endowment.getOwners();
        assertEq(owners.length, 1);
        assertEq(owners[0], endowmentTimelock);
        assertEq(endowment.getThreshold(), 1);
    }

    function _isProposalSubmitted() public pure override returns (bool) {
        return false;
    }

    function dirPath() public pure override returns (string memory) {
        return "src/ens/proposals/ep-idle-eth-to-endowment";
    }
}
