pragma solidity ^0.8.10;

import "./utils/Deployer.sol";

contract RetiredTest is Deployer {
    function setUp() public { }

    function testNodeInitCallsSucceed() public {
        // the node calls init() at block 1 and initialize() at the Feynman block, as block producer with gas price 0
        vm.txGasPrice(0);
        for (uint256 i; i < RETIRED_ADDRS.length; ++i) {
            vm.prank(block.coinbase);
            (bool ok,) = RETIRED_ADDRS[i].call(abi.encodeWithSignature("init()"));
            assertTrue(ok, "init() must succeed");
            vm.prank(block.coinbase);
            (ok,) = RETIRED_ADDRS[i].call(abi.encodeWithSignature("initialize()"));
            assertTrue(ok, "initialize() must succeed");
        }
    }

    function testRejectsNativeTransfers() public {
        address payable user = _getNextUserAddress();
        for (uint256 i; i < RETIRED_ADDRS.length; ++i) {
            uint256 balance = RETIRED_ADDRS[i].balance;
            vm.prank(user);
            (bool ok, bytes memory reason) = RETIRED_ADDRS[i].call{ value: 1 ether }("");
            assertFalse(ok, "transfer must revert");
            assertEq(reason.length, 0, "reverts without data");
            assertEq(RETIRED_ADDRS[i].balance, balance, "balance must not change");
        }
    }

    function testRejectsGovernanceUpdate() public {
        // GovHub sends updateParam to system contracts; a retired address must not accept one
        bytes memory data = abi.encodeWithSignature("updateParam(string,bytes)", "key", abi.encode(uint256(1)));
        vm.startPrank(GOV_HUB_ADDR);
        for (uint256 i; i < RETIRED_ADDRS.length; ++i) {
            (bool ok, bytes memory reason) = RETIRED_ADDRS[i].call(data);
            assertFalse(ok, "updateParam must revert");
            assertEq(reason.length, 0, "reverts without data");
        }
        vm.stopPrank();
    }

    function testRejectsUnknownCalls(bytes calldata data) public {
        // any call other than init() / initialize() must revert
        vm.assume(data.length > 0);
        if (data.length >= 4) {
            bytes4 selector = bytes4(data[:4]);
            vm.assume(selector != bytes4(keccak256("init()")) && selector != bytes4(keccak256("initialize()")));
        }
        for (uint256 i; i < RETIRED_ADDRS.length; ++i) {
            (bool ok, bytes memory reason) = RETIRED_ADDRS[i].call(data);
            assertFalse(ok, "unknown call must revert");
            assertEq(reason.length, 0, "reverts without data");
        }
    }
}
