// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ArcTestBase, MockERC20} from "./Arc.Base.t.sol";
import {ArcPair} from "../ArcPair.sol";
import {MemeToken} from "../MemeToken.sol";
import {ArcLaunchpad} from "../ArcLaunchpad.sol";

// ============================================================ pair handler + invariants

contract PairHandler is Test {
    ArcPair public pair;
    MockERC20 public t0;
    MockERC20 public t1;
    uint256 public kViolations;
    uint256 public swaps;

    constructor(ArcPair p) {
        pair = p;
        t0 = MockERC20(p.token0());
        t1 = MockERC20(p.token1());
    }

    function addLiquidity(uint256 a0, uint256 a1) external {
        a0 = bound(a0, 1e6, 1e24);
        a1 = bound(a1, 1e6, 1e24);
        t0.mint(address(pair), a0);
        t1.mint(address(pair), a1);
        try pair.mint(address(this)) {} catch {}
    }

    function removeLiquidity(uint256 frac) external {
        uint256 bal = pair.balanceOf(address(this));
        if (bal == 0) return;
        uint256 amt = bound(frac, 1, bal);
        pair.transfer(address(pair), amt);
        try pair.burn(address(this)) {} catch {}
    }

    function swap(uint256 amtIn, bool zeroForOne) external {
        uint256 r0 = pair.reserve0();
        uint256 r1 = pair.reserve1();
        if (r0 == 0 || r1 == 0) return;
        (uint256 rIn, uint256 rOut) = zeroForOne ? (r0, r1) : (r1, r0);
        amtIn = bound(amtIn, 1, rIn * 2);
        uint256 inFee = amtIn * (10000 - pair.feeBps());
        uint256 out = inFee * rOut / (rIn * 10000 + inFee);
        if (out == 0) return;
        (zeroForOne ? t0 : t1).mint(address(pair), amtIn);
        pair.swap(zeroForOne ? 0 : out, zeroForOne ? out : 0, address(this));
        ++swaps;
        if (uint256(pair.reserve0()) * pair.reserve1() < r0 * r1) ++kViolations;
    }
}

abstract contract ArcPairInvariantBase is ArcTestBase {
    PairHandler internal handler;
    ArcPair internal pair;

    function feeTier() internal pure virtual returns (uint256);

    function setUp() public override {
        super.setUp();
        pair = _newPair(feeTier());
        handler = new PairHandler(pair);
        // initialise so swaps are meaningful
        _seedPair(pair, 1_000_000e6, 1_000_000e6, address(handler));
        targetContract(address(handler));
    }

    function invariant_SwapsNeverDecreaseK() public view {
        assertEq(handler.kViolations(), 0);
    }

    function invariant_ReservesBackedByBalances() public view {
        assertGe(MockERC20(pair.token0()).balanceOf(address(pair)), pair.reserve0());
        assertGe(MockERC20(pair.token1()).balanceOf(address(pair)), pair.reserve1());
    }

    function invariant_MinimumLiquidityPermanentlyLocked() public view {
        assertEq(pair.balanceOf(DEAD), 1000);
        assertGe(pair.totalSupply(), 1000);
    }

    function invariant_LpSupplyAccounted() public view {
        assertEq(pair.balanceOf(DEAD) + pair.balanceOf(address(handler)) + pair.balanceOf(address(pair)), pair.totalSupply());
    }
}

contract ArcPairInvariant5bpsTest is ArcPairInvariantBase {
    function feeTier() internal pure override returns (uint256) {
        return 5;
    }
}

contract ArcPairInvariant30bpsTest is ArcPairInvariantBase {
    function feeTier() internal pure override returns (uint256) {
        return 30;
    }
}

contract ArcPairInvariant100bpsTest is ArcPairInvariantBase {
    function feeTier() internal pure override returns (uint256) {
        return 100;
    }
}

// ============================================================ launchpad handler + invariants

contract LaunchpadHandler is Test {
    ArcLaunchpad public lp;
    MockERC20 public usdc;
    address[] public tokens;
    address[] public creators;
    uint256 public graduations;

    constructor(ArcLaunchpad l, MockERC20 u, address[] memory t, address[] memory c) {
        lp = l;
        usdc = u;
        tokens = t;
        creators = c;
        usdc.mint(address(this), 1e30);
        usdc.approve(address(l), type(uint256).max);
        for (uint256 i; i < t.length; ++i) MemeToken(t[i]).approve(address(l), type(uint256).max);
    }

    function buy(uint256 idx, uint256 amt) external {
        address t = tokens[idx % tokens.length];
        if (lp.getCurve(t).graduated) return;
        amt = bound(amt, 1e3, 60_000e6);
        lp.buy(t, amt, 0);
        if (lp.getCurve(t).graduated) ++graduations;
    }

    function sell(uint256 idx, uint256 amt) external {
        address t = tokens[idx % tokens.length];
        if (lp.getCurve(t).graduated) return;
        uint256 bal = MemeToken(t).balanceOf(address(this));
        if (bal == 0) return;
        amt = bound(amt, 1, bal);
        try lp.sell(t, amt, 0) {} catch {}
    }

    function claim(uint256 idx) external {
        address c = creators[idx % creators.length];
        vm.prank(c);
        try lp.claimCreatorFees() {} catch {}
    }

    function tokenCount() external view returns (uint256) {
        return tokens.length;
    }
}

contract ArcLaunchpadInvariantTest is ArcTestBase {
    LaunchpadHandler internal handler;
    address[] internal toks;
    address[] internal creators;

    function setUp() public override {
        super.setUp();
        creators.push(creator);
        creators.push(alice);
        toks.push(_create(creator, 0));
        toks.push(_create(alice, 0));
        handler = new LaunchpadHandler(launchpad, usdc, toks, creators);
        targetContract(address(handler));
    }

    function invariant_UsdcConservation() public view {
        uint256 owed;
        for (uint256 i; i < creators.length; ++i) owed += launchpad.creatorFees(creators[i]);
        for (uint256 i; i < toks.length; ++i) owed += _curve(toks[i]).realUsdc;
        assertEq(usdc.balanceOf(address(launchpad)), owed);
    }

    function invariant_CurveStateConsistent() public view {
        for (uint256 i; i < toks.length; ++i) {
            ArcLaunchpad.Curve memory c = _curve(toks[i]);
            if (c.graduated) {
                assertEq(c.realUsdc, 0);
                assertEq(MemeToken(toks[i]).balanceOf(address(launchpad)), 0, "no tokens stranded");
                assertTrue(MemeToken(toks[i]).graduated());
                ArcPair p = ArcPair(c.pair);
                assertEq(p.balanceOf(DEAD), p.totalSupply());
                assertGt(p.totalSupply(), 0);
            } else {
                assertEq(c.realUsdc, c.virtualUsdc - START_VU, "real == virtual - initial");
                assertGe(c.virtualUsdc * c.virtualTokens, START_VU * 1_000_000_000e18, "k never decreases");
                assertLt(c.virtualUsdc, END_VU);
                // launchpad holds exactly the tokens not sold on the curve
                assertEq(MemeToken(toks[i]).balanceOf(address(launchpad)), c.virtualTokens);
                assertFalse(MemeToken(toks[i]).graduated());
            }
        }
    }
}
