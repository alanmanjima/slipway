// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ArcV2Base, MockDec} from "./ArcV2.Base.t.sol";
import {ArcStablePair} from "../ArcStablePair.sol";
import {ArcRouterV2} from "../ArcRouterV2.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @dev Drives a stable pool through the router and directly; records any k decrease on a swap.
contract StableHandler is Test {
    ArcStablePair public pair;
    ArcRouterV2 public router;
    MockDec public tA;
    MockDec public tB;
    bool public kDecreasedOnSwap;
    uint256 public swaps;
    uint256 public adds;
    uint256 public removes;
    uint256 public donations;

    constructor(ArcStablePair p, ArcRouterV2 r) {
        pair = p;
        router = r;
        tA = MockDec(p.token0());
        tB = MockDec(p.token1());
        tA.approve(address(r), type(uint256).max);
        tB.approve(address(r), type(uint256).max);
        p.approve(address(r), type(uint256).max);
    }

    function _k() internal view returns (uint256) {
        uint256 x = Math.mulDiv(pair.reserve0(), 1e18, pair.decimals0());
        uint256 y = Math.mulDiv(pair.reserve1(), 1e18, pair.decimals1());
        uint256 xy = Math.mulDiv(x, y, 1e18);
        return Math.mulDiv(xy, Math.mulDiv(x, x, 1e18) + Math.mulDiv(y, y, 1e18), 1e18);
    }

    function swapDirect(uint256 amt, bool dir) external {
        MockDec tin = dir ? tA : tB;
        uint256 rIn = dir ? pair.reserve0() : pair.reserve1();
        if (rIn < 1e3) return;
        amt = bound(amt, 1e3, rIn * 3);
        try pair.getAmountOut(amt, address(tin)) returns (uint256 out) {
            if (out == 0) return;
            uint256 k0 = _k();
            tin.mint(address(pair), amt);
            pair.swap(dir ? 0 : out, dir ? out : 0, address(this));
            if (_k() < k0) kDecreasedOnSwap = true;
            ++swaps;
        } catch {}
    }

    function swapRouter(uint256 amt, bool dir) external {
        MockDec tin = dir ? tA : tB;
        uint256 rIn = dir ? pair.reserve0() : pair.reserve1();
        if (rIn < 1e3) return;
        amt = bound(amt, 1e3, rIn * 3);
        tin.mint(address(this), amt);
        address[] memory pairs = new address[](1);
        pairs[0] = address(pair);
        address[] memory path = new address[](2);
        path[0] = address(tin);
        path[1] = address(dir ? tB : tA);
        uint256 k0 = _k();
        try router.swapExactIn(pairs, path, amt, 0, address(0xBEEF), block.timestamp) {
            if (_k() < k0) kDecreasedOnSwap = true;
            ++swaps;
        } catch {}
    }

    function addLiquidity(uint256 a0, uint256 a1) external {
        a0 = bound(a0, 1e6, 1e12);
        a1 = bound(a1, 1e6, 1e12);
        tA.mint(address(this), a0);
        tB.mint(address(this), a1);
        try router.addLiquidity(address(pair), a0, a1, 0, 0, address(this), block.timestamp) {
            ++adds;
        } catch {}
    }

    function removeLiquidity(uint256 frac) external {
        uint256 bal = pair.balanceOf(address(this));
        if (bal == 0) return;
        frac = bound(frac, 1, bal);
        try router.removeLiquidity(address(pair), frac, 0, 0, address(0xBEEF), block.timestamp) {
            ++removes;
        } catch {}
    }

    function donateAndSkimOrSync(uint256 amt, bool dir, bool sync_) external {
        amt = bound(amt, 1, 1e12);
        (dir ? tA : tB).mint(address(pair), amt);
        ++donations;
        if (sync_) pair.sync();
        else pair.skim(address(0xCAFE));
    }
}

/// forge-config: default.invariant.runs = 64
/// forge-config: default.invariant.depth = 100
contract ArcV2InvariantTest is ArcV2Base {
    ArcStablePair internal p;
    StableHandler internal h;

    function setUp() public override {
        super.setUp();
        p = _mkStable(address(a6), address(b6), 5);
        _seed(address(p), address(a6), 1_000_000e6, address(b6), 1_000_000e6, lp);
        h = new StableHandler(p, r);
        targetContract(address(h));
        bytes4[] memory sels = new bytes4[](5);
        sels[0] = StableHandler.swapDirect.selector;
        sels[1] = StableHandler.swapRouter.selector;
        sels[2] = StableHandler.addLiquidity.selector;
        sels[3] = StableHandler.removeLiquidity.selector;
        sels[4] = StableHandler.donateAndSkimOrSync.selector;
        targetSelector(FuzzSelector({addr: address(h), selectors: sels}));
    }

    /// k never decreased on any swap
    function invariant_KNeverDecreasesOnSwap() public view {
        assertFalse(h.kDecreasedOnSwap());
    }

    /// pool always holds at least what it records
    function invariant_BalancesCoverReserves() public view {
        assertGe(MockDec(p.token0()).balanceOf(address(p)), p.reserve0());
        assertGe(MockDec(p.token1()).balanceOf(address(p)), p.reserve1());
    }

    /// LP supply = holders (lp seeder, handler, dead lock, pair itself)
    function invariant_LpSupplyConserved() public view {
        uint256 held = p.balanceOf(lp) + p.balanceOf(address(h)) + p.balanceOf(address(0xdead)) + p.balanceOf(address(p))
            + p.balanceOf(address(r));
        assertEq(p.totalSupply(), held);
        assertGe(p.balanceOf(address(0xdead)), 1000);
    }

    /// router never custodies tokens or shares
    function invariant_RouterNeverHoldsFunds() public view {
        assertEq(a6.balanceOf(address(r)), 0);
        assertEq(b6.balanceOf(address(r)), 0);
        assertEq(p.balanceOf(address(r)), 0);
    }

    /// pool never goes empty (minimum liquidity lock)
    function invariant_ReservesNeverZero() public view {
        assertGt(p.reserve0(), 0);
        assertGt(p.reserve1(), 0);
    }

    /// token supply = pool + handler + sinks + seeder/others (no value created or destroyed)
    function invariant_TokenConservation() public view {
        uint256 total = a6.balanceOf(address(p)) + a6.balanceOf(address(h)) + a6.balanceOf(address(0xBEEF))
            + a6.balanceOf(address(0xCAFE)) + a6.balanceOf(lp) + a6.balanceOf(alice) + a6.balanceOf(bob)
            + a6.balanceOf(address(r));
        assertEq(total, a6.totalSupply());
    }
}
