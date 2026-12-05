pragma solidity ^0.8.10;

import "forge-std/console.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import "./utils/Deployer.sol";

interface IStakeCredit {
    function balanceOf(address account) external view returns (uint256);
    function totalPooledMSTC() external view returns (uint256);
    function totalSupply() external view returns (uint256);
    function getPooledMSTCByShares(uint256 shares) external view returns (uint256);
    function getSharesByPooledMSTC(uint256 mstcAmount) external view returns (uint256);
}

contract StakeHubTest is Deployer {
    // Add NodeID related events and errors
    event NodeIDAdded(address indexed validator, bytes32 nodeID);
    event NodeIDRemoved(address indexed validator, bytes32 nodeID);
    
    error ExceedsMaxNodeIDs();
    error DuplicateNodeID();
    error InvalidNodeID();

    event ConsensusAddressEdited(address indexed operatorAddress, address indexed newAddress);
    event CommissionRateEdited(address indexed operatorAddress, uint64 commissionRate);
    event DescriptionEdited(address indexed operatorAddress);
    event VoteAddressEdited(address indexed operatorAddress, bytes newVoteAddress);
    event RewardDistributed(address indexed operatorAddress, uint256 reward);
    event ValidatorSlashed(address indexed operatorAddress, uint256 jailUntil, uint256 slashAmount, uint8 slashType);
    event ValidatorUnjailed(address indexed operatorAddress);
    event Claimed(address indexed operatorAddress, address indexed delegator, uint256 mstcAmount);
    event AgentChanged(address indexed operatorAddress, address indexed oldAgent, address indexed newAgent);

    receive() external payable { }

    function setUp() public {
        vm.mockCall(address(0x66), bytes(""), hex"01");
    }

    function testCreateValidator() public {
        // create validator success
        (address validator,,,) = _createValidator(2000 ether);
        address consensusAddress = stakeHub.getValidatorConsensusAddress(validator);
        bytes memory voteAddress = stakeHub.getValidatorVoteAddress(validator);

        address operatorAddress = _getNextUserAddress();
        vm.startPrank(operatorAddress);

        // create failed with duplicate consensus address
        uint256 delegation = 2000 ether;
        uint256 toLock = stakeHub.LOCK_AMOUNT();
        StakeHub.Commission memory commission = StakeHub.Commission({ rate: 10, maxRate: 100, maxChangeRate: 5 });
        StakeHub.Description memory description = StakeHub.Description({
            moniker: string.concat("T", vm.toString(uint24(uint160(operatorAddress)))),
            identity: vm.toString(operatorAddress),
            website: vm.toString(operatorAddress),
            details: vm.toString(operatorAddress)
        });
        bytes memory blsPubKey = bytes.concat(
            hex"00000000000000000000000000000000000000000000000000000000", abi.encodePacked(operatorAddress)
        );
        bytes memory blsProof = new bytes(96);

        vm.expectRevert(StakeHub.DuplicateConsensusAddress.selector);
        stakeHub.createValidator{ value: delegation + toLock }(
            consensusAddress, blsPubKey, blsProof, commission, description
        );

        // create failed with duplicate vote address
        consensusAddress = address(uint160(uint256(keccak256(blsPubKey))));
        vm.expectRevert(StakeHub.DuplicateVoteAddress.selector);
        stakeHub.createValidator{ value: delegation + toLock }(
            consensusAddress, voteAddress, blsProof, commission, description
        );

        // create failed with duplicate moniker
        description = stakeHub.getValidatorDescription(validator);
        vm.expectRevert(StakeHub.DuplicateMoniker.selector);
        stakeHub.createValidator{ value: delegation + toLock }(
            consensusAddress, blsPubKey, blsProof, commission, description
        );
    }

    function testEditValidator() public {
        // create validator
        (address validator,,,) = _createValidator(2000 ether);
        vm.startPrank(validator);

        // edit failed because of `UpdateTooFrequently`
        vm.expectRevert(StakeHub.UpdateTooFrequently.selector);
        stakeHub.editConsensusAddress(address(1));

        // edit consensus address
        vm.warp(block.timestamp + 1 days);
        address newConsensusAddress = address(0x1234);
        vm.expectEmit(true, true, false, true, address(stakeHub));
        emit ConsensusAddressEdited(validator, newConsensusAddress);
        stakeHub.editConsensusAddress(newConsensusAddress);
        address realConsensusAddr = stakeHub.getValidatorConsensusAddress(validator);
        assertEq(realConsensusAddr, newConsensusAddress);

        // edit commission rate
        vm.warp(block.timestamp + 1 days);
        vm.expectRevert(StakeHub.InvalidCommission.selector);
        stakeHub.editCommissionRate(110);
        vm.expectRevert(StakeHub.InvalidCommission.selector);
        stakeHub.editCommissionRate(16);
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit CommissionRateEdited(validator, 15);
        stakeHub.editCommissionRate(15);
        StakeHub.Commission memory realComm = stakeHub.getValidatorCommission(validator);
        assertEq(realComm.rate, 15);

        // edit description
        vm.warp(block.timestamp + 1 days);
        StakeHub.Description memory description = stakeHub.getValidatorDescription(validator);
        description.moniker = "Test";
        description.website = "Test";
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit DescriptionEdited(validator);
        stakeHub.editDescription(description);
        StakeHub.Description memory realDesc = stakeHub.getValidatorDescription(validator);
        assertNotEq(realDesc.moniker, "Test"); // edit moniker will be ignored
        assertEq(realDesc.website, "Test");

        // edit vote address
        vm.warp(block.timestamp + 1 days);
        bytes memory newVoteAddress =
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001234";
        bytes memory blsProof = new bytes(96);
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit VoteAddressEdited(validator, newVoteAddress);
        stakeHub.editVoteAddress(newVoteAddress, blsProof);
        bytes memory realVoteAddr = stakeHub.getValidatorVoteAddress(validator);
        assertEq(realVoteAddr, newVoteAddress);

        vm.stopPrank();
    }

    function testRotatedConsensusAddressCannotManageNodeIDs() public {
        (address validator, address oldConsensusAddress,,) = _createValidator(2000 ether);

        vm.warp(block.timestamp + 1 days);
        address newConsensusAddress = address(0x1234);

        vm.prank(validator);
        stakeHub.editConsensusAddress(newConsensusAddress);

        // The old mapping is intentionally retained for slash/reward resolution,
        // but it must not authorize validator-admin actions anymore.
        assertEq(stakeHub.consensusToOperator(oldConsensusAddress), validator);

        bytes32[] memory nodeIDs = new bytes32[](1);
        nodeIDs[0] = bytes32(uint256(0xDEAD));

        vm.expectRevert(StakeHub.ValidatorNotExisted.selector);
        vm.prank(oldConsensusAddress);
        stakeHub.addNodeIDs(nodeIDs);

        vm.expectEmit(true, true, false, false);
        emit NodeIDAdded(validator, nodeIDs[0]);
        vm.prank(newConsensusAddress);
        stakeHub.addNodeIDs(nodeIDs);

        address[] memory validatorsToQuery = new address[](1);
        validatorsToQuery[0] = validator;
        (, bytes32[][] memory result) = stakeHub.getNodeIDs(validatorsToQuery);
        assertEq(result[0].length, 1, "Should have 1 NodeID");
        assertEq(result[0][0], nodeIDs[0], "NodeID should match");
    }

    function testDelegate() public {
        address delegator = _getNextUserAddress();
        (address validator,, address credit,) = _createValidator(2000 ether);
        vm.startPrank(delegator);

        // failed with too small delegation amount
        vm.expectRevert(StakeHub.DelegationAmountTooSmall.selector);
        stakeHub.delegate{ value: 1 }(validator, false);

        // success case
        uint256 mstcAmount = 100 ether;
        stakeHub.delegate{ value: mstcAmount }(validator, false);
        uint256 shares = IStakeCredit(credit).balanceOf(delegator);
        assertEq(shares, mstcAmount);
        uint256 pooledMSTC = IStakeCredit(credit).getPooledMSTCByShares(shares);
        assertEq(pooledMSTC, mstcAmount);

        vm.stopPrank();
    }

    function testUndelegate() public {
        address delegator = _getNextUserAddress();
        (address validator,, address credit,) = _createValidator(2000 ether);
        vm.startPrank(delegator);

        uint256 mstcAmount = 100 ether;
        stakeHub.delegate{ value: mstcAmount }(validator, false);
        uint256 shares = IStakeCredit(credit).balanceOf(delegator);

        // failed with not enough shares
        vm.expectRevert(StakeCredit.InsufficientBalance.selector);
        stakeHub.undelegate(validator, shares + 1);

        // success case
        stakeHub.undelegate(validator, shares / 2);

        // claim failed
        vm.expectRevert(StakeCredit.NoClaimableUnbondRequest.selector);
        stakeHub.claim(validator, 0);

        // claim success
        vm.warp(block.timestamp + 7 days);
        uint256 balanceBefore = delegator.balance;
        vm.expectEmit(true, true, false, true, address(stakeHub));
        emit Claimed(validator, delegator, mstcAmount / 2);
        stakeHub.claim(validator, 0);
        uint256 balanceAfter = delegator.balance;
        assertEq(balanceAfter - balanceBefore, mstcAmount / 2);

        vm.stopPrank();
    }

    function testUndelegateAll() public {
        uint256 selfDelegation = 2000 ether;
        uint256 toLock = stakeHub.LOCK_AMOUNT();
        (address validator,, address credit,) = _createValidator(selfDelegation);
        uint256 _totalShares = IStakeCredit(credit).totalSupply();
        assertEq(_totalShares, selfDelegation + toLock, "wrong total shares");
        uint256 _totalPooledMSTC = IStakeCredit(credit).totalPooledMSTC();
        assertEq(_totalPooledMSTC, selfDelegation + toLock, "wrong total pooled MSTC");

        vm.startPrank(validator);

        // 1. undelegate all
        stakeHub.undelegate(validator, selfDelegation);
        _totalShares = IStakeCredit(credit).totalSupply();
        assertEq(_totalShares, toLock, "wrong total shares");
        _totalPooledMSTC = IStakeCredit(credit).totalPooledMSTC();
        assertEq(_totalPooledMSTC, toLock, "wrong total pooled MSTC");

        // 2. delegate again
        stakeHub.delegate{ value: selfDelegation }(validator, false);
        _totalShares = IStakeCredit(credit).totalSupply();
        assertEq(_totalShares, selfDelegation + toLock, "wrong total shares");
        _totalPooledMSTC = IStakeCredit(credit).totalPooledMSTC();
        assertEq(_totalPooledMSTC, selfDelegation + toLock, "wrong total pooled MSTC");

        vm.stopPrank();
    }

    function testRedelegate() public {
        address delegator = _getNextUserAddress();
        (address validator1,, address credit1,) = _createValidator(2000 ether);
        (address validator2,, address credit2,) = _createValidator(2000 ether);
        vm.startPrank(delegator);

        uint256 mstcAmount = 100 ether;
        stakeHub.delegate{ value: mstcAmount }(validator1, false);
        uint256 oldShares = IStakeCredit(credit1).balanceOf(delegator);

        // failed with too small redelegation amount
        vm.expectRevert(StakeHub.DelegationAmountTooSmall.selector);
        stakeHub.redelegate(validator1, validator2, 1, false);

        // failed with not enough shares
        vm.expectRevert(StakeCredit.InsufficientBalance.selector);
        stakeHub.redelegate(validator1, validator2, oldShares + 1, false);

        // success case
        uint256 redelegateFeeRate = stakeHub.redelegateFeeRate();
        uint256 feeBase = stakeHub.REDELEGATE_FEE_RATE_BASE();
        uint256 redelegateFee = mstcAmount * redelegateFeeRate / feeBase;
        uint256 expectedShares = (mstcAmount - redelegateFee) * IStakeCredit(credit2).totalSupply()
            / (IStakeCredit(credit2).totalPooledMSTC() + redelegateFee);
        stakeHub.redelegate(validator1, validator2, oldShares, false);
        uint256 newShares = IStakeCredit(credit2).balanceOf(delegator);
        assertEq(newShares, expectedShares);

        vm.stopPrank();

        // self redelegate failed because of `SelfDelegationNotEnough`
        uint256 selfDelegation = 2000 ether;
        vm.expectRevert(StakeHub.SelfDelegationNotEnough.selector);
        vm.prank(validator1);
        stakeHub.redelegate(validator1, validator2, selfDelegation, false);
    }

    function testReceiveMSTC() public {
        // send to stakeHub directly
        (bool success,) = address(stakeHub).call{ value: 1 ether }("");
        assertTrue(!success);
        (success,) = address(stakeHub).call{ value: 1 ether }(hex"12");
        assertTrue(!success);

        // send to credit contract directly
        (,, address credit,) = _createValidator(2000 ether);
        (success,) = credit.call{ value: 1 ether }("");
        assertTrue(!success);
        (success,) = credit.call{ value: 1 ether }(hex"12");
        assertTrue(!success);

        // send to credit contract by stakeHub
        vm.deal(address(stakeHub), 1 ether);
        vm.prank(address(stakeHub));
        (success,) = credit.call{ value: 1 ether }("");
        assertTrue(success);
    }

    function testDistributeReward() public {
        address delegator = _getNextUserAddress();
        uint256 selfDelegation = 2000 ether;
        (address validator,, address credit,) = _createValidator(selfDelegation);

        // 1. delegate 100 MSTC and get 100 * 1e18 shares
        uint256 delegation = 100 ether;
        vm.prank(delegator);
        stakeHub.delegate{ value: delegation }(validator, false);
        uint256 shares = IStakeCredit(credit).balanceOf(delegator);
        assertEq(shares, delegation);

        // 2. distribute reward
        uint256 reward = 100 ether;
        address consensusAddress = stakeHub.getValidatorConsensusAddress(validator);
        vm.expectEmit(true, true, false, true, address(stakeHub));
        emit RewardDistributed(validator, reward);
        vm.deal(VALIDATOR_CONTRACT_ADDR, VALIDATOR_CONTRACT_ADDR.balance + reward);
        vm.prank(VALIDATOR_CONTRACT_ADDR);
        stakeHub.distributeReward{ value: reward }(consensusAddress);

        // 3. check shares
        // reward: 100 ether
        // commissionToValidator: reward(100 ether) * commissionRate(10/10000) = 0.1 ether
        // preTotalPooledMSTC: locked amount(1 ether) + selfDelegation(2000 ether) + delegation(100 ether) + (reward - commissionToValidator)(99.9 ether) = 2200.9 ether
        // preTotalShares: locked shares(1 ether) + selfDelegation(2000 ether) + delegation(100 ether)
        // curTotalShares: preTotalShares + commissionToValidator * preTotalShares  / preTotalPooledMSTC = 2101095460947794084238
        // curTotalPooledMSTC: preTotalPooledMSTC + commissionToValidator = 2201 ether
        // expectedMstcAmount: shares(100 ether) * curTotalPooledMSTC / curTotalShares
        uint256 _totalShares = IStakeCredit(credit).totalSupply();
        assertEq(_totalShares, 2101095460947794084238, "wrong total shares");
        uint256 expectedMstcAmount = shares * 2201 ether / uint256(2101095460947794084238);
        uint256 realMstcAmount = IStakeCredit(credit).getPooledMSTCByShares(shares);
        assertEq(realMstcAmount, expectedMstcAmount, "wrong MSTC amount");

        // 4. undelegate and submit new delegate
        vm.prank(delegator);
        stakeHub.undelegate(validator, shares);

        // totalShares: 2101095460947794084238 - 100 ether = 2001095460947794084238
        // totalPooledMSTC: 2201 ether - (100 ether + 99.9 ether * 100 / 2101 ) = 2096245121370775821038
        // newShares: 100 ether * totalShares / totalPooledMSTC
        uint256 _totalPooledMSTC = IStakeCredit(credit).totalPooledMSTC();
        assertEq(_totalPooledMSTC, 2096245121370775821038, "wrong total pooled MSTC");
        uint256 expectedShares = 100 ether * uint256(2001095460947794084238) / uint256(2096245121370775821038);
        address newDelegator = _getNextUserAddress();
        vm.prank(newDelegator);
        stakeHub.delegate{ value: delegation }(validator, false);
        uint256 newShares = IStakeCredit(credit).balanceOf(newDelegator);
        assertEq(newShares, expectedShares, "wrong new shares");
    }

    function testDowntimeSlash() public {
        // totalShares: 2100095458884494749761
        // totalPooledMSTC: 2200 ether
        uint256 selfDelegation = 2000 ether;
        uint256 reward = 100 ether;
        (address validator,, address credit,) = _createValidator(selfDelegation);
        _createValidator(selfDelegation); // create 2 validator to avoid empty jail

        address delegator = _getNextUserAddress();
        vm.prank(delegator);
        stakeHub.delegate{ value: 100 ether }(validator, false);

        address consensusAddress = stakeHub.getValidatorConsensusAddress(validator);
        vm.deal(VALIDATOR_CONTRACT_ADDR, VALIDATOR_CONTRACT_ADDR.balance + reward);
        vm.prank(VALIDATOR_CONTRACT_ADDR);
        stakeHub.distributeReward{ value: reward }(consensusAddress);

        uint256 preDelegatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(delegator));
        uint256 preValidatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(validator));

        vm.startPrank(SLASH_CONTRACT_ADDR);

        // downtime slash type: 1
        uint256 slashAmt = stakeHub.downtimeSlashAmount();
        uint256 slashTime = stakeHub.downtimeJailTime();
        vm.expectEmit(true, false, false, false, address(stakeHub));
        emit ValidatorSlashed(validator, block.timestamp + slashTime, slashAmt, 1);
        stakeHub.downtimeSlash(consensusAddress);
        uint256 curValidatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(validator));
        assertApproxEqAbs(preValidatorMstcAmount, curValidatorMstcAmount + slashAmt, 1); // there may be 1 delta due to the precision

        // check delegator's share
        uint256 curDelegatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(delegator));
        assertApproxEqAbs(preDelegatorMstcAmount, curDelegatorMstcAmount, 1); // there may be 1 delta due to the precision

        // unjail
        (, bool jailed,) = stakeHub.getValidatorBasicInfo(validator);
        assertEq(jailed, true);
        vm.expectRevert();
        stakeHub.unjail(validator);
        vm.warp(block.timestamp + slashTime + 1);
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit ValidatorUnjailed(validator);
        stakeHub.unjail(validator);
        (, jailed,) = stakeHub.getValidatorBasicInfo(validator);
        assertEq(jailed, false);

        vm.stopPrank();
    }

    function testDoubleSignSlash() public {
        // totalShares: 2100095458884494749761
        // totalPooledMSTC: 2200 ether
        uint256 selfDelegation = 2000 ether;
        uint256 reward = 100 ether;
        (address validator,, address credit,) = _createValidator(selfDelegation);

        address delegator = _getNextUserAddress();
        vm.prank(delegator);
        stakeHub.delegate{ value: 100 ether }(validator, false);

        address consensusAddress = stakeHub.getValidatorConsensusAddress(validator);
        vm.deal(VALIDATOR_CONTRACT_ADDR, VALIDATOR_CONTRACT_ADDR.balance + reward);
        vm.prank(VALIDATOR_CONTRACT_ADDR);
        stakeHub.distributeReward{ value: reward }(consensusAddress);

        uint256 preDelegatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(delegator));

        vm.startPrank(SLASH_CONTRACT_ADDR);

        // double sign slash type: 0
        vm.expectEmit(true, false, false, false, address(stakeHub)); // as slash amount may vary by 1, we don't check the event data
        emit ValidatorSlashed(validator, 0, 0, 0);
        stakeHub.doubleSignSlash(consensusAddress);

        // check delegator's share
        uint256 curDelegatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(delegator));
        assertApproxEqAbs(preDelegatorMstcAmount, curDelegatorMstcAmount, 1); // there may be 1 delta due to the precision
    }

    function testMaliciousVoteSlash() public {
        // totalShares: 2100095458884494749761
        // totalPooledMSTC: 2200 ether
        uint256 selfDelegation = 2000 ether;
        uint256 reward = 100 ether;
        (address validator,, address credit,) = _createValidator(selfDelegation);

        address delegator = _getNextUserAddress();
        vm.prank(delegator);
        stakeHub.delegate{ value: 100 ether }(validator, false);

        address consensusAddress = stakeHub.getValidatorConsensusAddress(validator);
        bytes memory voteAddr = stakeHub.getValidatorVoteAddress(validator);
        vm.deal(VALIDATOR_CONTRACT_ADDR, VALIDATOR_CONTRACT_ADDR.balance + reward);
        vm.prank(VALIDATOR_CONTRACT_ADDR);
        stakeHub.distributeReward{ value: reward }(consensusAddress);

        uint256 preDelegatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(delegator));

        // malicious vote slash type: 2
        vm.expectEmit(true, false, false, false, address(stakeHub)); // as slash amount may vary by 1, we don't check the event data
        emit ValidatorSlashed(validator, 0, 0, 2);
        vm.prank(SLASH_CONTRACT_ADDR);
        stakeHub.maliciousVoteSlash(voteAddr);

        // check delegator's share
        uint256 curDelegatorMstcAmount =
            IStakeCredit(credit).getPooledMSTCByShares(IStakeCredit(credit).balanceOf(delegator));
        assertApproxEqAbs(preDelegatorMstcAmount, curDelegatorMstcAmount, 1); // there may be 1 delta due to the precision
    }

    function testUpdateValidatorSetV2() public {
        uint256 length = stakeHub.maxElectedValidators();
        address[] memory newConsensusAddrs = new address[](length);
        uint64[] memory newVotingPower = new uint64[](length);
        bytes[] memory newVoteAddrs = new bytes[](length);
        address operatorAddress;
        address consensusAddress;
        uint64 votingPower;
        bytes memory voteAddress;
        for (uint256 i; i < length; ++i) {
            votingPower = (2000 + uint64(i) * 2 + 1) * 1e8;
            (operatorAddress,,,) = _createValidator(uint256(votingPower) * 1e10);
            consensusAddress = stakeHub.getValidatorConsensusAddress(operatorAddress);
            voteAddress = stakeHub.getValidatorVoteAddress(operatorAddress);
            newConsensusAddrs[length - i - 1] = consensusAddress;
            newVotingPower[length - i - 1] = votingPower;
            newVoteAddrs[length - i - 1] = voteAddress;
        }
        vm.prank(block.coinbase);
        vm.txGasPrice(0);
        mstValidatorSet.updateValidatorSetV2(newConsensusAddrs, newVotingPower, newVoteAddrs);
    }

    function testAgent() external {
        // create validator
        (address validator,,,) = _createValidator(2000 ether);
        vm.startPrank(validator);

        // edit failed because of `UpdateTooFrequently`
        vm.expectRevert(StakeHub.UpdateTooFrequently.selector);
        stakeHub.editConsensusAddress(address(1));

        // update agent
        address newAgent = validator;
        vm.expectRevert(StakeHub.InvalidAgent.selector);
        stakeHub.updateAgent(newAgent);

        newAgent = address(0x1234);
        vm.expectEmit(true, true, false, true, address(stakeHub));
        emit AgentChanged(validator, address(0), newAgent);
        stakeHub.updateAgent(newAgent);

        vm.stopPrank();

        vm.startPrank(newAgent);
        // edit consensus address
        vm.warp(block.timestamp + 1 days);
        address newConsensusAddress = address(0x1234);
        vm.expectEmit(true, true, false, true, address(stakeHub));
        emit ConsensusAddressEdited(validator, newConsensusAddress);
        stakeHub.editConsensusAddress(newConsensusAddress);
        address realConsensusAddr = stakeHub.getValidatorConsensusAddress(validator);
        assertEq(realConsensusAddr, newConsensusAddress);

        // edit commission rate
        vm.warp(block.timestamp + 1 days);
        vm.expectRevert(StakeHub.InvalidCommission.selector);
        stakeHub.editCommissionRate(110);
        vm.expectRevert(StakeHub.InvalidCommission.selector);
        stakeHub.editCommissionRate(16);
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit CommissionRateEdited(validator, 15);
        stakeHub.editCommissionRate(15);
        StakeHub.Commission memory realComm = stakeHub.getValidatorCommission(validator);
        assertEq(realComm.rate, 15);

        // edit description
        vm.warp(block.timestamp + 1 days);
        StakeHub.Description memory description = stakeHub.getValidatorDescription(validator);
        description.moniker = "Test";
        description.website = "Test";
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit DescriptionEdited(validator);
        stakeHub.editDescription(description);
        StakeHub.Description memory realDesc = stakeHub.getValidatorDescription(validator);
        assertNotEq(realDesc.moniker, "Test"); // edit moniker will be ignored
        assertEq(realDesc.website, "Test");

        // edit vote address
        vm.warp(block.timestamp + 1 days);
        bytes memory newVoteAddress =
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001234";
        bytes memory blsProof = new bytes(96);
        vm.expectEmit(true, false, false, true, address(stakeHub));
        emit VoteAddressEdited(validator, newVoteAddress);
        stakeHub.editVoteAddress(newVoteAddress, blsProof);
        bytes memory realVoteAddr = stakeHub.getValidatorVoteAddress(validator);
        assertEq(realVoteAddr, newVoteAddress);

        vm.stopPrank();
    }

    function testGetNodeIDs() public {
         // Set maxNodeIDs through governance
         uint256 currentMaxNodeIDs = stakeHub.maxNodeIDs();
         if (currentMaxNodeIDs != 5) {
             vm.prank(GOV_HUB_ADDR);
             stakeHub.updateParam("maxNodeIDs", abi.encode(uint256(5)));
         }
 
         // Create two validators
         (address validator1,,,) = _createValidator(2000 ether);
         (address validator2,,,) = _createValidator(2000 ether);
 
         // Add NodeIDs to validator1
         bytes32[] memory nodeIDs1 = new bytes32[](2);
         nodeIDs1[0] = bytes32(0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef);
         nodeIDs1[1] = bytes32(0xabcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890);
         vm.startPrank(validator1);
         stakeHub.addNodeIDs(nodeIDs1);
         vm.stopPrank();
 
         // Add NodeIDs to validator2
         bytes32[] memory nodeIDs2 = new bytes32[](2);
         nodeIDs2[0] = bytes32(0x1111111111111111111111111111111111111111111111111111111111111111);
         nodeIDs2[1] = bytes32(0x2222222222222222222222222222222222222222222222222222222222222222);
         vm.startPrank(validator2);
         stakeHub.addNodeIDs(nodeIDs2);
         vm.stopPrank();
 
         // Test getNodeIDs with both validators
         address[] memory validatorsToQuery = new address[](2);
         validatorsToQuery[0] = validator1;
         validatorsToQuery[1] = validator2;
 
         (address[] memory consensusAddresses, bytes32[][] memory result) = stakeHub.getNodeIDs(validatorsToQuery);
         assertEq(result.length, 2, "Should return results for both validators");
         assertEq(consensusAddresses.length, 2, "Should return consensus addresses for both validators");
         assertEq(result[0].length, 2, "Validator1 should have 2 NodeIDs");
         assertEq(result[1].length, 2, "Validator2 should have 2 NodeIDs");
         assertEq(result[0][0], nodeIDs1[0], "First NodeID of validator1 should match");
         assertEq(result[0][1], nodeIDs1[1], "Second NodeID of validator1 should match");
         assertEq(result[1][0], nodeIDs2[0], "First NodeID of validator2 should match");
         assertEq(result[1][1], nodeIDs2[1], "Second NodeID of validator2 should match");
     }

    function testRemoveNodeIDs() public {
        // Set maxNodeIDs through governance
        uint256 currentMaxNodeIDs = stakeHub.maxNodeIDs();
        if (currentMaxNodeIDs != 5) {
            vm.prank(GOV_HUB_ADDR);
            stakeHub.updateParam("maxNodeIDs", abi.encode(uint256(5)));
        }

        // Create a validator
        (address validator,,,) = _createValidator(2000 ether);

        // Add initial NodeIDs
        bytes32[] memory initialNodeIDs = new bytes32[](3);
        initialNodeIDs[0] = bytes32(0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef);
        initialNodeIDs[1] = bytes32(0xabcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890);
        initialNodeIDs[2] = bytes32(0x1111111111111111111111111111111111111111111111111111111111111111);
        vm.startPrank(validator);
        stakeHub.addNodeIDs(initialNodeIDs);

        // Remove some NodeIDs
        bytes32[] memory nodeIDsToRemove = new bytes32[](2);
        nodeIDsToRemove[0] = initialNodeIDs[0];
        nodeIDsToRemove[1] = initialNodeIDs[2];

        // Test event emissions
        vm.expectEmit(true, true, false, false);
        emit NodeIDRemoved(validator, initialNodeIDs[0]);
        vm.expectEmit(true, true, false, false);
        emit NodeIDRemoved(validator, initialNodeIDs[2]);

        stakeHub.removeNodeIDs(nodeIDsToRemove);

        // Verify the removal
        address[] memory validatorsToQuery = new address[](1);
        validatorsToQuery[0] = validator;
        (, bytes32[][] memory result) = stakeHub.getNodeIDs(validatorsToQuery);
        
        assertEq(result[0].length, 1, "Should have 1 remaining NodeID");
        assertEq(result[0][0], initialNodeIDs[1], "Remaining NodeID should match");

        // Test removing all NodeIDs
        bytes32[] memory removeAll = new bytes32[](0);
        vm.expectEmit(true, true, false, false);
        emit NodeIDRemoved(validator, initialNodeIDs[1]);
        stakeHub.removeNodeIDs(removeAll);

        // Verify all NodeIDs are removed
        (, result) = stakeHub.getNodeIDs(validatorsToQuery);
        assertEq(result[0].length, 0, "Should have no NodeIDs remaining");
    }

    function testAddNodeIDs() public {
        // Set maxNodeIDs through governance
        uint256 currentMaxNodeIDs = stakeHub.maxNodeIDs();
        if (currentMaxNodeIDs != 5) {
            vm.prank(GOV_HUB_ADDR);
            stakeHub.updateParam("maxNodeIDs", abi.encode(uint256(5)));
        }

        // Create a validator
        (address validator,,,) = _createValidator(2000 ether);

        // Add initial NodeIDs to reach exactly 5
        bytes32[] memory initialNodeIDs = new bytes32[](5);
        initialNodeIDs[0] = bytes32(0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef);
        initialNodeIDs[1] = bytes32(0xabcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890);
        initialNodeIDs[2] = bytes32(0x1111111111111111111111111111111111111111111111111111111111111111);
        initialNodeIDs[3] = bytes32(0x2222222222222222222222222222222222222222222222222222222222222222);
        initialNodeIDs[4] = bytes32(0x3333333333333333333333333333333333333333333333333333333333333333);

        // Test event emissions
        vm.startPrank(validator);
        vm.expectEmit(true, true, false, false);
        emit NodeIDAdded(validator, initialNodeIDs[0]);
        vm.expectEmit(true, true, false, false);
        emit NodeIDAdded(validator, initialNodeIDs[1]);
        vm.expectEmit(true, true, false, false);
        emit NodeIDAdded(validator, initialNodeIDs[2]);
        vm.expectEmit(true, true, false, false);
        emit NodeIDAdded(validator, initialNodeIDs[3]);
        vm.expectEmit(true, true, false, false);
        emit NodeIDAdded(validator, initialNodeIDs[4]);

        stakeHub.addNodeIDs(initialNodeIDs);

        // Verify the addition
        address[] memory validatorsToQuery = new address[](1);
        validatorsToQuery[0] = validator;
        (, bytes32[][] memory result) = stakeHub.getNodeIDs(validatorsToQuery);
        
        assertEq(result[0].length, 5, "Should have 5 NodeIDs");
        assertEq(result[0][0], initialNodeIDs[0], "First NodeID should match");
        assertEq(result[0][1], initialNodeIDs[1], "Second NodeID should match");
        assertEq(result[0][2], initialNodeIDs[2], "Third NodeID should match");
        assertEq(result[0][3], initialNodeIDs[3], "Fourth NodeID should match");
        assertEq(result[0][4], initialNodeIDs[4], "Fifth NodeID should match");

        // Test error cases
        // Test with too many NodeIDs - use unique NodeIDs to avoid DuplicateNodeID error
        bytes32[] memory tooManyNodeIDs = new bytes32[](1);
        tooManyNodeIDs[0] = bytes32(0x4444444444444444444444444444444444444444444444444444444444444444);
        vm.expectRevert(ExceedsMaxNodeIDs.selector);
        stakeHub.addNodeIDs(tooManyNodeIDs);
    }
}
