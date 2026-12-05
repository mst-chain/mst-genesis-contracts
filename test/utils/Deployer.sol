pragma solidity ^0.8.10;

import "forge-std/Test.sol";

import "./interface/IMSTValidatorSet.sol";
import "./interface/IGovHub.sol";
import "./interface/ISlashIndicator.sol";
import "./interface/ISystemReward.sol";
import "./interface/IStakeHub.sol";
import "./interface/IStakeCredit.sol";
import "./interface/IMSTGovernor.sol";
import "./interface/IGovToken.sol";
import "./interface/IMSTTimelock.sol";

contract Deployer is Test {
    // system contract address
    address payable public constant VALIDATOR_CONTRACT_ADDR = payable(0x0000000000000000000000000000000000001000);
    address public constant SLASH_CONTRACT_ADDR = payable(0x0000000000000000000000000000000000001001);
    address payable public constant SYSTEM_REWARD_ADDR = payable(0x0000000000000000000000000000000000001002);
    address public constant GOV_HUB_ADDR = payable(0x0000000000000000000000000000000000001007);
    address payable public constant STAKE_HUB_ADDR = payable(0x0000000000000000000000000000000000002002);
    address payable public constant STAKE_CREDIT_ADDR = payable(0x0000000000000000000000000000000000002003);
    address payable public constant GOVERNOR_ADDR = payable(0x0000000000000000000000000000000000002004);
    address public constant GOV_TOKEN_ADDR = payable(0x0000000000000000000000000000000000002005);
    address payable public constant TIMELOCK_ADDR = payable(0x0000000000000000000000000000000000002006);

    // retired system addresses (see contracts/Retired.sol)
    address[8] internal RETIRED_ADDRS = [
        0x0000000000000000000000000000000000001003,
        0x0000000000000000000000000000000000001004,
        0x0000000000000000000000000000000000001005,
        0x0000000000000000000000000000000000001006,
        0x0000000000000000000000000000000000001008,
        0x0000000000000000000000000000000000002000,
        0x0000000000000000000000000000000000002001,
        0x0000000000000000000000000000000000003000
    ];

    MSTValidatorSet public mstValidatorSet;
    SlashIndicator public slashIndicator;
    SystemReward public systemReward;
    GovHub public govHub;
    StakeHub public stakeHub;
    StakeCredit public stakeCredit;
    MSTGovernor public governor;
    GovToken public govToken;
    MSTTimelock public timelock;


    bytes32 internal nextUser = keccak256(abi.encodePacked("user address"));

    event paramChange(string key, bytes value);

    constructor() {
        // please use the following command to run the test on mainnet fork instead: forge test --rpc-url ${fork_url}
        // vm.createSelectFork("mst");
        assertEq(block.chainid, 4646);

        // setup system contracts
        mstValidatorSet = MSTValidatorSet(VALIDATOR_CONTRACT_ADDR);
        vm.label(address(mstValidatorSet), "Validator");
        slashIndicator = SlashIndicator(SLASH_CONTRACT_ADDR);
        vm.label(address(slashIndicator), "SlashIndicator");
        systemReward = SystemReward(SYSTEM_REWARD_ADDR);
        vm.label(address(systemReward), "SystemReward");
        govHub = GovHub(GOV_HUB_ADDR);
        vm.label(address(govHub), "GovHub");
        stakeHub = StakeHub(STAKE_HUB_ADDR);
        vm.label(address(stakeHub), "StakeHub");
        stakeCredit = StakeCredit(STAKE_CREDIT_ADDR);
        vm.label(address(stakeCredit), "StakeCredit");
        governor = MSTGovernor(GOVERNOR_ADDR);
        vm.label(address(governor), "MSTGovernor");
        govToken = GovToken(GOV_TOKEN_ADDR);
        vm.label(address(govToken), "GovToken");
        timelock = MSTTimelock(TIMELOCK_ADDR);
        vm.label(address(timelock), "MSTTimelock");

        // set the latest code
        bytes memory deployedCode = vm.getDeployedCode("MSTValidatorSet.sol:MSTValidatorSet");
        vm.etch(VALIDATOR_CONTRACT_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("SlashIndicator.sol:SlashIndicator");
        vm.etch(SLASH_CONTRACT_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("SystemReward.sol:SystemReward");
        vm.etch(SYSTEM_REWARD_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("GovHub.sol:GovHub");
        vm.etch(GOV_HUB_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("StakeHub.sol:StakeHub");
        vm.etch(STAKE_HUB_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("StakeCredit.sol:StakeCredit");
        vm.etch(STAKE_CREDIT_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("MSTGovernor.sol:MSTGovernor");
        vm.etch(GOVERNOR_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("GovToken.sol:GovToken");
        vm.etch(GOV_TOKEN_ADDR, deployedCode);
        deployedCode = vm.getDeployedCode("MSTTimelock.sol:MSTTimelock");
        vm.etch(TIMELOCK_ADDR, deployedCode);

        // retired system addresses: all carry the same stub
        deployedCode = vm.getDeployedCode("Retired.sol:Retired");
        for (uint256 i; i < RETIRED_ADDRS.length; ++i) {
            vm.etch(RETIRED_ADDRS[i], deployedCode);
        }
    }

    function _getNextUserAddress() internal returns (address payable) {
        address payable user = payable(address(uint160(uint256(nextUser))));
        nextUser = keccak256(abi.encodePacked(nextUser));
        vm.deal(user, 10_000 ether);
        return user;
    }

    function _updateParamByGovHub(bytes memory key, bytes memory value, address addr) internal {
        vm.startPrank(address(TIMELOCK_ADDR));
        govHub.updateParam(string(key), value, addr);
        vm.stopPrank();
    }

    function _createValidator(uint256 delegation)
        internal
        returns (address operatorAddress, address consensusAddress, address credit, bytes memory voteAddress)
    {
        uint256 toLock = stakeHub.LOCK_AMOUNT();

        operatorAddress = _getNextUserAddress();
        StakeHub.Commission memory commission = StakeHub.Commission({ rate: 10, maxRate: 100, maxChangeRate: 5 });
        StakeHub.Description memory description = StakeHub.Description({
            moniker: string.concat("T", vm.toString(uint24(uint160(operatorAddress)))),
            identity: vm.toString(operatorAddress),
            website: vm.toString(operatorAddress),
            details: vm.toString(operatorAddress)
        });
        voteAddress = bytes.concat(
            hex"00000000000000000000000000000000000000000000000000000000", abi.encodePacked(operatorAddress)
        );
        bytes memory blsProof = new bytes(96);
        consensusAddress = address(uint160(uint256(keccak256(voteAddress))));

        vm.prank(operatorAddress);
        stakeHub.createValidator{ value: delegation + toLock }(
            consensusAddress, voteAddress, blsProof, commission, description
        );

        credit = stakeHub.getValidatorCreditContract(operatorAddress);
    }

    function _batchCreateValidators(uint256 number)
        internal
        returns (
            address[] memory operatorAddrs,
            address[] memory consensusAddrs,
            uint64[] memory votingPowers,
            bytes[] memory voteAddrs
        )
    {
        operatorAddrs = new address[](number);
        consensusAddrs = new address[](number);
        votingPowers = new uint64[](number);
        voteAddrs = new bytes[](number);

        address operatorAddress;
        address consensusAddress;
        uint64 votingPower;
        bytes memory voteAddress;
        for (uint256 i; i < number; ++i) {
            votingPower = 2000 * 1e8;
            (operatorAddress, consensusAddress,, voteAddress) = _createValidator(uint256(votingPower) * 1e10);

            operatorAddrs[i] = operatorAddress;
            consensusAddrs[i] = consensusAddress;
            votingPowers[i] = votingPower;
            voteAddrs[i] = voteAddress;
        }
    }
}
