// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.17;

/**
 * @title Retired
 * @notice Code for the retired system addresses that MST Chain no longer uses:
 *   0x1003, 0x1004, 0x1005, 0x1006, 0x1008, 0x2000, 0x2001 and 0x3000.
 * @dev The node calls `init()` on 0x1003-0x1006 and 0x2000 at block 1, and `initialize()` on 0x3000 when
 *   Feynman activates. Both are accepted as no-ops, so a new chain can start with this code at genesis.
 */
contract Retired {
    function init() external pure { }

    function initialize() external pure { }
}
