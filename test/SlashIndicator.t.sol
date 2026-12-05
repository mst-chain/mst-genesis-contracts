pragma solidity ^0.8.10;

import "./utils/Deployer.sol";

contract SlashIndicatorTest is Deployer {
    event validatorSlashed(address indexed validator0);
    event ValidatorSlashed(address indexed operatorAddress, uint256 jailUntil, uint256 slashAmount, uint8 slashType);

    uint256 public burnRatio;
    uint256 public burnRatioScale;
    uint256 public systemRewardBaseRatio;
    uint256 public systemRewardRatioScale;

    address public coinbase;
    address public validator0;
    address public validatorLast;

    uint256 public constant MISDEMEANOR_THRESHOLD = 250;
    uint256 public constant FELONY_THRESHOLD = 700;

    function setUp() public {
        burnRatio =
            mstValidatorSet.isSystemRewardIncluded() ? mstValidatorSet.burnRatio() : mstValidatorSet.INIT_BURN_RATIO();
        burnRatioScale = mstValidatorSet.BLOCK_FEES_RATIO_SCALE();

        systemRewardBaseRatio = mstValidatorSet.isSystemRewardIncluded()
            ? mstValidatorSet.systemRewardBaseRatio()
            : mstValidatorSet.INIT_SYSTEM_REWARD_RATIO();
        systemRewardRatioScale = mstValidatorSet.BLOCK_FEES_RATIO_SCALE();

        address[] memory validators = mstValidatorSet.getValidators();
        validator0 = validators[0];
        validatorLast = validators[validators.length - 1];

        coinbase = block.coinbase;
        vm.deal(coinbase, 100 ether);

        // set gas price to zero to send system slash tx
        vm.txGasPrice(0);
        vm.mockCall(address(0x66), bytes(""), hex"01");
    }

    function testGov() public {
        bytes memory key = "misdemeanorThreshold";
        bytes memory value = bytes(hex"0000000000000000000000000000000000000000000000000000000000000064"); // 100
        _updateParamByGovHub(key, value, address(slashIndicator));
        assertEq(slashIndicator.misdemeanorThreshold(), 100);

        key = "felonyThreshold";
        value = bytes(hex"00000000000000000000000000000000000000000000000000000000000000c8"); // 200
        _updateParamByGovHub(key, value, address(slashIndicator));
        assertEq(slashIndicator.felonyThreshold(), 200);

        key = "felonySlashRewardRatio";
        value = bytes(hex"0000000000000000000000000000000000000000000000000000000000000032"); // 50
        _updateParamByGovHub(key, value, address(slashIndicator));
        assertEq(slashIndicator.felonySlashRewardRatio(), 50);
    }

    function testSlash() public {
        vm.expectRevert(bytes("the message sender must be the block producer"));
        slashIndicator.slash(validator0);

        vm.startPrank(coinbase);
        (, uint256 origin) = slashIndicator.getSlashIndicator(validator0);
        for (uint256 i = 1; i < 10; ++i) {
            vm.expectEmit(true, false, false, true, address(slashIndicator));
            emit validatorSlashed(validator0);
            slashIndicator.slash(validator0);
            vm.roll(block.number + 1);
            (, uint256 count) = slashIndicator.getSlashIndicator(validator0);
            assertEq(origin + i, count);
        }
        vm.stopPrank();
    }

    function testMaintenance() public {
        vm.prank(validator0);
        mstValidatorSet.enterMaintenance();

        (, uint256 countBefore) = slashIndicator.getSlashIndicator(validator0);
        vm.prank(coinbase);
        slashIndicator.slash(validator0);
        (, uint256 countAfter) = slashIndicator.getSlashIndicator(validator0);
        assertEq(countAfter, countBefore);

        vm.prank(validator0);
        vm.expectRevert(bytes("can not enter Temporary Maintenance"));
        mstValidatorSet.enterMaintenance();

        // exit maintenance
        vm.prank(validator0);
        mstValidatorSet.exitMaintenance();
        vm.roll(block.number + 1);
        vm.prank(coinbase);
        slashIndicator.slash(validator0);
        (, countAfter) = slashIndicator.getSlashIndicator(validator0);
        assertEq(countAfter, countBefore + 1);

        vm.prank(validator0);
        vm.expectRevert(bytes("can not enter Temporary Maintenance"));
        mstValidatorSet.enterMaintenance();
    }

    function testMisdemeanor() public {
        (, address[] memory consensusAddrs, uint64[] memory votingPowers, bytes[] memory voteAddrs) =
            _batchCreateValidators(21);

        vm.startPrank(coinbase);
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        uint256 _deposit = 1 ether;
        uint256 _incoming = _calcIncoming(_deposit);
        mstValidatorSet.deposit{ value: _deposit }(consensusAddrs[0]);
        assertEq(_incoming, mstValidatorSet.getIncoming(consensusAddrs[0]));

        for (uint256 i; i < MISDEMEANOR_THRESHOLD; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(consensusAddrs[0]);
        }
        (, uint256 count) = slashIndicator.getSlashIndicator(consensusAddrs[0]);
        assertEq(MISDEMEANOR_THRESHOLD, count);
        assertEq(0, mstValidatorSet.getIncoming(consensusAddrs[0]));

        // enter maintenance, cannot be slashed
        vm.roll(block.number + 1);
        slashIndicator.slash(consensusAddrs[0]);
        (, count) = slashIndicator.getSlashIndicator(consensusAddrs[0]);
        assertEq(MISDEMEANOR_THRESHOLD, count);

        address[] memory newVals = new address[](3);
        uint64[] memory newVotingPowers = new uint64[](3);
        bytes[] memory newVoteAddrs = new bytes[](3);
        for (uint256 i; i < 3; ++i) {
            newVals[i] = consensusAddrs[i];
            newVotingPowers[i] = votingPowers[i];
            newVoteAddrs[i] = voteAddrs[i];
        }
        mstValidatorSet.updateValidatorSetV2(newVals, newVotingPowers, newVoteAddrs);

        mstValidatorSet.deposit{ value: 2 ether }(newVals[0]);
        assertEq(_incoming * 2, mstValidatorSet.getIncoming(newVals[0]));

        // slash from the post-clean count up to the misdemeanor threshold (derived from
        // live state so it needn't be retuned when thresholds change)
        (, count) = slashIndicator.getSlashIndicator(newVals[0]);
        for (uint256 i = count; i < MISDEMEANOR_THRESHOLD; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(newVals[0]);
        }
        (, count) = slashIndicator.getSlashIndicator(newVals[0]);
        assertEq(MISDEMEANOR_THRESHOLD, count);
        assertEq(0, mstValidatorSet.getIncoming(newVals[0]));
        assertEq(_incoming, mstValidatorSet.getIncoming(newVals[1]));
        assertEq(_incoming, mstValidatorSet.getIncoming(newVals[2]));

        mstValidatorSet.deposit{ value: _deposit }(newVals[1]);
        assertEq(_incoming * 2, mstValidatorSet.getIncoming(newVals[1]));
        for (uint256 i; i < MISDEMEANOR_THRESHOLD; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(newVals[1]);
        }
        assertEq(_incoming, mstValidatorSet.getIncoming(newVals[0]));
        assertEq(0, mstValidatorSet.getIncoming(newVals[1]));
        assertEq(_incoming * 2, mstValidatorSet.getIncoming(newVals[2]));

        assertEq(_incoming * 2, mstValidatorSet.getIncoming(newVals[2]));
        for (uint256 i; i < MISDEMEANOR_THRESHOLD; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(newVals[2]);
        }
        assertEq(_incoming * 2, mstValidatorSet.getIncoming(newVals[0]));
        assertEq(_incoming, mstValidatorSet.getIncoming(newVals[1]));
        assertEq(0, mstValidatorSet.getIncoming(newVals[2]));
        vm.stopPrank();
    }

    function testFelony() public {
        (, address[] memory consensusAddrs, uint64[] memory votingPowers, bytes[] memory voteAddrs) =
            _batchCreateValidators(3);

        vm.startPrank(coinbase);
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        uint256 _deposit = 1 ether;
        uint256 _incoming = _calcIncoming(_deposit);
        mstValidatorSet.deposit{ value: _deposit }(consensusAddrs[0]);
        assertEq(_incoming, mstValidatorSet.getIncoming(consensusAddrs[0]));

        for (uint256 i; i < MISDEMEANOR_THRESHOLD; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(consensusAddrs[0]);
        }
        (, uint256 count) = slashIndicator.getSlashIndicator(consensusAddrs[0]);
        assertEq(MISDEMEANOR_THRESHOLD, count);
        assertEq(0, mstValidatorSet.getIncoming(consensusAddrs[0]));
        vm.stopPrank();

        vm.prank(consensusAddrs[0]);
        mstValidatorSet.exitMaintenance();

        vm.startPrank(coinbase);
        mstValidatorSet.deposit{ value: _deposit }(consensusAddrs[0]);
        for (uint256 i; i < FELONY_THRESHOLD - MISDEMEANOR_THRESHOLD; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(consensusAddrs[0]);
        }
        (, count) = slashIndicator.getSlashIndicator(consensusAddrs[0]);
        assertEq(0, count);
        assertEq(0, mstValidatorSet.getIncoming(consensusAddrs[0]));
        assertEq(_incoming, mstValidatorSet.getIncoming(consensusAddrs[1]));
        assertEq(_incoming, mstValidatorSet.getIncoming(consensusAddrs[2]));

        address[] memory vals = mstValidatorSet.getValidators();
        assertEq(2, vals.length);
        vm.stopPrank();
    }

    function testClean() public {
        (, address[] memory consensusAddrs, uint64[] memory votingPowers, bytes[] memory voteAddrs) =
            _batchCreateValidators(20);

        // case 1: all clean.
        vm.startPrank(coinbase);
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        for (uint256 i; i < consensusAddrs.length; ++i) {
            vm.roll(block.number + 1);
            slashIndicator.slash(consensusAddrs[i]);
        }

        // do clean
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        uint256 count;
        for (uint256 i; i < consensusAddrs.length; ++i) {
            (, count) = slashIndicator.getSlashIndicator(consensusAddrs[i]);
            assertEq(0, count);
        }

        // case 2: all stay.
        uint256 slashCount = 1 + slashIndicator.felonyThreshold() / slashIndicator.DECREASE_RATE();
        for (uint256 i; i < consensusAddrs.length; ++i) {
            for (uint256 j; j < slashCount; ++j) {
                vm.roll(block.number + 1);
                slashIndicator.slash(consensusAddrs[i]);
            }
        }

        // do clean
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        for (uint256 i; i < consensusAddrs.length; ++i) {
            (, count) = slashIndicator.getSlashIndicator(consensusAddrs[i]);
            assertEq(1, count);
        }

        // case 3: partial stay.
        for (uint256 i; i < 10; ++i) {
            for (uint256 j; j < slashCount; ++j) {
                vm.roll(block.number + 1);
                slashIndicator.slash(consensusAddrs[2 * i]);
            }
            vm.roll(block.number + 1);
            slashIndicator.slash(consensusAddrs[2 * i + 1]);
        }

        // do clean
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        for (uint256 i; i < 10; ++i) {
            (, count) = slashIndicator.getSlashIndicator(consensusAddrs[i]);
            if (i % 2 == 0) {
                assertEq(2, count);
            } else {
                assertEq(0, count);
            }
        }

        vm.stopPrank();
    }

    function testDoubleSignSlash() public {
        // mock data
        address mockValidator = 0x23618e81E3f5cdF7f54C3d65f7FBc0aBf5B21E8f;
        bytes memory headerA =
            hex"f90378a08dbe74fa430a45b790f395f7848d0b9cb07a7f1c1fa824ab57cd9c7f23948813a01dcc4de8dec75d7aab85b567b6ccd41ad312451b948a7413f0a142fd40d493479423618e81e3f5cdf7f54c3d65f7fbc0abf5b21e8fa008e4c392c04765122993245b63744ed5a89402c2532a3277ed13afad67bd4357a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421b90100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000284015896d98401c9c38080846b093c20b90117da8301070888636462373534386288676f312e32352e30836c696e0076c23dbaf8b4823fffb8608facadd027b4742b63cc7f9f3110ee8d8c28f0ad7b06271d6acd09d75b6c48d7ed2c5989f9b5378eb8ab2697d264d4b601935c9d4d7a5e050f0e33e80c6637f04cf63965a3edcae2c90aba915ef0f74606f5f164be26017e2fe8fb37f4d7c10ff84c84015896d7a0b0a88c751b85b3c9b4b9b0a71b8c6290b32326cb6201fe9801c705f477356b4484015896d8a08dbe74fa430a45b790f395f7848d0b9cb07a7f1c1fa824ab57cd9c7f23948813807dea87465309462d7c3fa25198e68b289e836e38a7bed3e50df1db1950b3dec82711e3ff479fccdaa53bfbe3f49bc148c9a000bc5d39a928029bd995d2206b3200a000000000000000000000000000000000000000000000000000000000000000c888000000000000000080a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b4218080a00000000000000000000000000000000000000000000000000000000000000000a0e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";
        bytes memory headerB =
            hex"f90378a08dbe74fa430a45b790f395f7848d0b9cb07a7f1c1fa824ab57cd9c7f23948813a01dcc4de8dec75d7aab85b567b6ccd41ad312451b948a7413f0a142fd40d493479423618e81e3f5cdf7f54c3d65f7fbc0abf5b21e8fa00000000000000000000000000000000000000000000000000000000000000001a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421b90100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000284015896d98401c9c38080846b093c20b90117da8301070888636462373534386288676f312e32352e30836c696e0076c23dbaf8b4823fffb8608facadd027b4742b63cc7f9f3110ee8d8c28f0ad7b06271d6acd09d75b6c48d7ed2c5989f9b5378eb8ab2697d264d4b601935c9d4d7a5e050f0e33e80c6637f04cf63965a3edcae2c90aba915ef0f74606f5f164be26017e2fe8fb37f4d7c10ff84c84015896d7a0b0a88c751b85b3c9b4b9b0a71b8c6290b32326cb6201fe9801c705f477356b4484015896d8a08dbe74fa430a45b790f395f7848d0b9cb07a7f1c1fa824ab57cd9c7f23948813800000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001a000000000000000000000000000000000000000000000000000000000000000c888000000000000000080a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b4218080a00000000000000000000000000000000000000000000000000000000000000000a0e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";

        uint256 mockEvidenceHeight = block.number - 1;
        bytes memory mockOutput = bytes.concat(abi.encodePacked(mockValidator), abi.encodePacked(mockEvidenceHeight));
        vm.mockCall(address(0x68), bytes(""), mockOutput);
        vm.mockCall(
            address(stakeHub), abi.encodeCall(stakeHub.consensusToOperator, (mockValidator)), abi.encode(mockValidator)
        );

        vm.prank(_getNextUserAddress());
        vm.expectRevert(StakeHub.ValidatorNotExisted.selector);
        slashIndicator.submitDoubleSignEvidence(headerA, headerB);
    }

    // Regression for SRC-2026-791: after a consensus-key rotation the evidence carries the
    // old key (K_old) while the active set already holds the new key (K_new), so
    // SlashIndicator.felony(K_old) misses and eviction relies on StakeHub.felony(K_new).
    function testDoubleSignSlashEvictsAfterConsensusKeyRotation() public {
        (
            address[] memory operatorAddrs,
            address[] memory consensusAddrs,
            uint64[] memory votingPowers,
            bytes[] memory voteAddrs
        ) = _batchCreateValidators(3);

        vm.prank(coinbase);
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        address operator = operatorAddrs[0];
        address kOld = consensusAddrs[0];
        address kNew = address(uint160(uint256(keccak256("rotated-consensus-key"))));
        assertTrue(mstValidatorSet.isCurrentValidator(kOld));

        // rotate the consensus key to K_new in StakeHub
        vm.warp(block.timestamp + 1 days + 1); // pass UpdateTooFrequently
        vm.prank(operator);
        stakeHub.editConsensusAddress(kNew);

        // active set syncs K_new, drops K_old
        consensusAddrs[0] = kNew;
        vm.prank(coinbase);
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);
        assertFalse(mstValidatorSet.isCurrentValidator(kOld));
        assertTrue(mstValidatorSet.isCurrentValidator(kNew));

        // evidence is signed with K_old (precompile 0x68 returns the old signer)
        uint256 mockEvidenceHeight = block.number - 1;
        bytes memory mockOutput = bytes.concat(abi.encodePacked(kOld), abi.encodePacked(mockEvidenceHeight));
        vm.mockCall(address(0x68), bytes(""), mockOutput);

        vm.prank(_getNextUserAddress());
        slashIndicator.submitDoubleSignEvidence(hex"01", hex"02");

        assertFalse(mstValidatorSet.isCurrentValidator(kNew));
    }

    function testMaliciousVoteSlash() public {
        if (!slashIndicator.enableMaliciousVoteSlash()) {
            bytes memory key = "enableMaliciousVoteSlash";
            bytes memory value = bytes(hex"0000000000000000000000000000000000000000000000000000000000000001");
            _updateParamByGovHub(key, value, address(slashIndicator));
        }

        (
            address[] memory operatorAddrs,
            address[] memory consensusAddrs,
            uint64[] memory votingPowers,
            bytes[] memory voteAddrs
        ) = _batchCreateValidators(20);
        vm.prank(coinbase);
        mstValidatorSet.updateValidatorSetV2(consensusAddrs, votingPowers, voteAddrs);

        // case1: valid finality evidence: same target block
        uint256 srcNumA = block.number - 20;
        uint256 tarNumA = block.number - 10;
        uint256 srcNumB = block.number - 15;
        uint256 tarNumB = tarNumA;
        SlashIndicator.VoteData memory voteA;
        voteA.srcNum = srcNumA;
        voteA.srcHash = blockhash(srcNumA);
        voteA.tarNum = tarNumA;
        voteA.tarHash = blockhash(tarNumA);
        voteA.sig =
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001";

        SlashIndicator.VoteData memory voteB;
        voteB.srcNum = srcNumB;
        voteB.srcHash = blockhash(srcNumB);
        voteB.tarNum = tarNumB;
        voteB.tarHash = blockhash(tarNumB);
        voteB.sig =
            hex"000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000002";

        SlashIndicator.FinalityEvidence memory evidence;
        evidence.voteA = voteA;
        evidence.voteB = voteB;
        evidence.voteAddr = voteAddrs[0];

        vm.expectEmit(true, false, false, false, address(stakeHub));
        emit ValidatorSlashed(operatorAddrs[0], 0, 0, 2); // only check operator address
        vm.prank(_getNextUserAddress());
        slashIndicator.submitFinalityViolationEvidence(evidence);
    }

    function _calcIncoming(uint256 value) internal view returns (uint256 incoming) {
        uint256 turnLength = mstValidatorSet.getTurnLength();
        uint256 systemRewardAntiMEVRatio = mstValidatorSet.systemRewardAntiMEVRatio();
        uint256 systemRewardRatio = systemRewardBaseRatio;
        if (turnLength > 1 && systemRewardAntiMEVRatio > 0) {
            systemRewardRatio += systemRewardAntiMEVRatio * (block.number % turnLength) / (turnLength - 1);
        }
        uint256 toSystemReward = (value * systemRewardBaseRatio) / systemRewardRatioScale;
        uint256 toBurn = (value * burnRatio) / burnRatioScale;
        incoming = value - toSystemReward - toBurn;
    }
}
