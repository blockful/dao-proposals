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
    address constant rolesModifier = 0xa23BEBFD3628D6Dd7B0638c147db11d9B6FaBD59;
    address constant allowanceModule = 0xCFbFaC74C26F8647cBDb8c5caf80BB5b32E43134;
    uint256 constant expectedProposalId =
        73_135_762_538_066_428_203_677_903_372_834_353_881_376_061_241_279_202_342_537_960_945_050_091_903_953;

    uint256 timelockEthBefore;
    uint256 endowmentEthBefore;
    uint256 timelockUsdcBefore;

    function _selectFork() public override {
        vm.createSelectFork({ blockNumber: 26_607_323, urlOrAlias: "mainnet" });
    }

    function _proposer() public pure override returns (address) {
        return 0x1D5460F896521aD685Ea4c3F2c679Ec0b6806359; // coltron.eth
    }

    function _beforeProposal() public override {
        assertEq(proposalId, expectedProposalId);

        bytes32 node = namehash(bytes("endowment.ensdao.eth"));
        address resolver = IENSRegistryWithFallback(ENSConstants.ENS_REGISTRY).resolver(node);
        assertEq(IEthTLDResolver(resolver).addr(node), address(endowment));

        address[] memory owners = endowment.getOwners();
        assertEq(owners.length, 1);
        assertEq(owners[0], endowmentTimelock);
        assertEq(endowment.getThreshold(), 1);
        _assertModules();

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
        _assertModules();
    }

    function _assertModules() internal view {
        (address[] memory modules, address next) = endowment.getModulesPaginated(address(0x1), 10);
        assertEq(modules.length, 2);
        assertEq(modules[0], rolesModifier);
        assertEq(modules[1], allowanceModule);
        assertEq(next, address(0x1));
    }

    function _isProposalSubmitted() public pure override returns (bool) {
        return true;
    }

    function dirPath() public pure override returns (string memory) {
        return "src/ens/proposals/ep-idle-eth-to-endowment";
    }
}
