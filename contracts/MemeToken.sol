// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Fixed-supply burnable memecoin whose designated graduation pool is locked until graduation.
contract MemeToken is ERC20, ERC20Burnable, ReentrancyGuard {
    address public immutable launchpad;
    address public immutable lockedPair;
    bool public graduated;

    error InvalidPair();
    error OnlyLaunchpad();
    error AlreadyGraduated();
    error PairLocked();

    constructor(string memory name_, string memory symbol_, address lockedPair_) ERC20(name_, symbol_) {
        if (lockedPair_ == address(0)) revert InvalidPair();
        launchpad = msg.sender;
        lockedPair = lockedPair_;
        _mint(msg.sender, 1_000_000_000e18);
    }

    /// @notice Permanently unlock transfers to the designated pool; callable only by the deploying launchpad.
    function markGraduated() external nonReentrant {
        if (msg.sender != launchpad) revert OnlyLaunchpad();
        if (graduated) revert AlreadyGraduated();
        graduated = true;
    }

    function _update(address from, address to, uint256 value) internal override {
        if (!graduated && to == lockedPair) revert PairLocked();
        super._update(from, to, value);
    }
}
