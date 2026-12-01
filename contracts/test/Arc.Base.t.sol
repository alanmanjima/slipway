// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ArcPair} from "../ArcPair.sol";
import {ArcFactory} from "../ArcFactory.sol";
import {ArcRouter} from "../ArcRouter.sol";
import {MemeToken} from "../MemeToken.sol";
import {ArcLaunchpad} from "../ArcLaunchpad.sol";

/// @dev Plain 6-decimal mock used for both the mock USDC and the second stable token.
contract MockERC20 is ERC20 {
    constructor(string memory n, string memory s) ERC20(n, s) {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amt) external {
        _mint(to, amt);
    }
}

abstract contract ArcTestBase is Test {
    MockERC20 internal usdc;
    MockERC20 internal stable;
    ArcFactory internal factory;
    ArcRouter internal router;
    ArcLaunchpad internal launchpad;

    address internal creator = makeAddr("creator");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal attacker = makeAddr("attacker");

    /// @dev graduationTarget: 40,000 USDC raw. Virtual USDC starts at 10,000 and ends at 50,000.
    uint256 internal constant TARGET = 40_000e6;
    uint256 internal constant START_VU = TARGET / 4;
    uint256 internal constant END_VU = (TARGET / 4) * 5;
    uint256 internal constant FUNDS = 10_000_000e6;
    address internal constant DEAD = address(0xdead);

    function setUp() public virtual {
        usdc = new MockERC20("Mock USDC", "mUSDC");
        stable = new MockERC20("Mock Stable", "mSTB");
        factory = new ArcFactory();
        router = new ArcRouter(address(factory));
        launchpad = new ArcLaunchpad(address(usdc), address(factory), TARGET);
        address[4] memory users = [creator, alice, bob, attacker];
        for (uint256 i; i < users.length; ++i) {
            usdc.mint(users[i], FUNDS);
            stable.mint(users[i], FUNDS);
            vm.startPrank(users[i]);
            usdc.approve(address(launchpad), type(uint256).max);
            usdc.approve(address(router), type(uint256).max);
            stable.approve(address(router), type(uint256).max);
            vm.stopPrank();
        }
    }

    // ------------------------------------------------------------ helpers

    function _create(address who, uint256 initialBuy) internal returns (address token) {
        vm.prank(who);
        token = launchpad.createToken("Meme", "MEME", "a meme", initialBuy, 0);
    }

    function _buy(address who, address token, uint256 amt) internal returns (uint256 out) {
        vm.prank(who);
        out = launchpad.buy(token, amt, 0);
    }

    function _sell(address who, address token, uint256 amt) internal returns (uint256 out) {
        vm.startPrank(who);
        MemeToken(token).approve(address(launchpad), amt);
        out = launchpad.sell(token, amt, 0);
        vm.stopPrank();
    }

    /// @dev Graduate `token` with a single oversized buy from `who`.
    function _graduate(address who, address token) internal {
        _buy(who, token, FUNDS);
        assertTrue(launchpad.getCurve(token).graduated);
    }

    function _curve(address token) internal view returns (ArcLaunchpad.Curve memory) {
        return launchpad.getCurve(token);
    }

    function _newPair(uint256 fee) internal returns (ArcPair p) {
        p = ArcPair(factory.createPair(address(usdc), address(stable), fee));
    }

    /// @dev Seed a pair directly (no router) with 1:1 liquidity of `amt` each.
    function _seedPair(ArcPair p, uint256 amt0, uint256 amt1, address lpTo) internal returns (uint256 lp) {
        MockERC20(p.token0()).mint(address(p), amt0);
        MockERC20(p.token1()).mint(address(p), amt1);
        lp = p.mint(lpTo);
    }
}
