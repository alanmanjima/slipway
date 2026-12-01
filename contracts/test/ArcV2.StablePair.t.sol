// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2Base, MockDec} from "./ArcV2.Base.t.sol";
import {ArcStablePair} from "../ArcStablePair.sol";
import {ArcPair} from "../ArcPair.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract ArcV2StablePairTest is ArcV2Base {
    ArcStablePair internal p;
    ArcPair internal cp;
    address internal t0;
    address internal t1;
    address internal constant DEAD = address(0xdead);

    function setUp() public override {
        super.setUp();
        p = _mkStable(address(a6), address(b6), 5);
        cp = _mkCp(address(a6), address(b6), 5);
        t0 = p.token0();
        t1 = p.token1();
    }

    function _seedP(uint256 a0, uint256 a1) internal returns (uint256) {
        return _seed(address(p), t0, a0, t1, a1, lp);
    }

    // ---------------------------------------------------------- constructor

    function test_Constructor_SetsImmutables() public view {
        assertEq(p.factory(), address(sF));
        assertEq(p.feeBps(), 5);
        assertEq(p.decimals0(), 1e6);
        assertEq(p.decimals1(), 1e6);
        assertTrue(p.token0() < p.token1());
        assertTrue(p.isStable());
        assertEq(p.MINIMUM_LIQUIDITY(), 1000);
    }

    function test_Constructor_18DecimalsRecorded() public {
        ArcStablePair q = _mkStable(address(a6), address(d18), 1);
        uint256 da = q.token0() == address(a6) ? q.decimals0() : q.decimals1();
        uint256 dd = q.token0() == address(d18) ? q.decimals0() : q.decimals1();
        assertEq(da, 1e6);
        assertEq(dd, 1e18);
    }

    function test_Constructor_RevertsUnsortedOrZeroTokens() public {
        vm.expectRevert(ArcStablePair.InvalidTokens.selector);
        new ArcStablePair(t1, t0, 5);
        vm.expectRevert(ArcStablePair.InvalidTokens.selector);
        new ArcStablePair(t0, t0, 5);
        vm.expectRevert(ArcStablePair.InvalidTokens.selector);
        new ArcStablePair(address(0), t0, 5);
    }

    function test_Constructor_RevertsBadFee() public {
        uint256[4] memory bad = [uint256(0), 2, 30, 100];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(ArcStablePair.InvalidFee.selector);
            new ArcStablePair(t0, t1, bad[i]);
        }
    }

    function test_Constructor_RevertsDecimalsAbove18() public {
        MockDec weird = new MockDec("W", "W", 19);
        (address x, address y) = address(weird) < address(a6) ? (address(weird), address(a6)) : (address(a6), address(weird));
        vm.expectRevert(ArcStablePair.InvalidDecimals.selector);
        new ArcStablePair(x, y, 5);
    }

    // ---------------------------------------------------------- mint

    function test_FirstMint_MatchesArcPair() public {
        uint256 lpStable = _seed(address(p), t0, 1_000e6, t1, 4_000e6, alice);
        uint256 lpCp = _seed(address(cp), t0, 1_000e6, t1, 4_000e6, alice);
        assertEq(lpStable, Math.sqrt(1_000e6 * 4_000e6) - 1000);
        assertEq(lpStable, lpCp);
        assertEq(p.balanceOf(alice), cp.balanceOf(alice));
        assertEq(p.balanceOf(DEAD), 1000);
        assertEq(p.totalSupply(), cp.totalSupply());
        assertEq(p.reserve0(), cp.reserve0());
        assertEq(p.reserve1(), cp.reserve1());
    }

    function test_FirstMint_EmitsMintAndSync() public {
        MockDec(t0).mint(address(p), 1_000e6);
        MockDec(t1).mint(address(p), 2_000e6);
        vm.expectEmit(true, false, false, true, address(p));
        emit ArcStablePair.Sync(uint112(1_000e6), uint112(2_000e6));
        vm.expectEmit(true, false, false, true, address(p));
        emit ArcStablePair.Mint(address(this), 1_000e6, 2_000e6);
        p.mint(alice);
    }

    function test_FirstMint_RevertsAtOrBelowMinimum() public {
        MockDec(t0).mint(address(p), 1000);
        MockDec(t1).mint(address(p), 1000);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.mint(alice);
    }

    function test_FirstMint_RevertsOneSided() public {
        MockDec(t0).mint(address(p), 1e12);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.mint(alice);
    }

    function test_SecondMint_IsProportional() public {
        _seedP(1_000e6, 1_000e6);
        uint256 supply = p.totalSupply();
        MockDec(t0).mint(address(p), 100e6);
        MockDec(t1).mint(address(p), 100e6);
        uint256 liq = p.mint(bob);
        assertEq(liq, supply / 10);
        assertEq(p.balanceOf(bob), liq);
        assertEq(p.reserve0(), 1_100e6);
        assertEq(p.reserve1(), 1_100e6);
    }

    function test_SecondMint_NoDepositReverts() public {
        _seedP(1_000e6, 1_000e6);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.mint(bob);
    }

    function test_Mint_RevertsInvalidRecipient() public {
        MockDec(t0).mint(address(p), 1_000e6);
        MockDec(t1).mint(address(p), 1_000e6);
        address[4] memory bad = [address(0), address(p), t0, t1];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(ArcStablePair.InvalidRecipient.selector);
            p.mint(bad[i]);
        }
    }

    function test_Mint_RevertsReserveOverflow() public {
        // 1e20 raw 6-decimal units == 1e32 normalized (the bound); one more is rejected.
        MockDec(t0).mint(address(p), 1e20 + 1);
        MockDec(t1).mint(address(p), 1e20 + 1);
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        p.mint(alice);
        // the constant-product pair has no such normalized bound
        MockDec(t0).mint(address(cp), 1e20 + 1);
        MockDec(t1).mint(address(cp), 1e20 + 1);
        cp.mint(alice);
    }

    function test_Mint_AtExactBoundSucceeds() public {
        MockDec(t0).mint(address(p), 1e20);
        MockDec(t1).mint(address(p), 1e20);
        p.mint(alice);
        assertEq(p.reserve0(), 1e20);
    }

    // ---------------------------------------------------------- burn

    function test_Burn_ReturnsProRataAndEmits() public {
        uint256 liq = _seedP(1_000e6, 3_000e6);
        uint256 supply = p.totalSupply();
        vm.prank(lp);
        p.transfer(address(p), liq / 2);
        uint256 e0 = Math.mulDiv(liq / 2, 1_000e6, supply);
        uint256 e1 = Math.mulDiv(liq / 2, 3_000e6, supply);
        vm.expectEmit(true, true, false, true, address(p));
        emit ArcStablePair.Burn(address(this), e0, e1, bob);
        (uint256 a0, uint256 a1) = p.burn(bob);
        assertEq(a0, e0);
        assertEq(a1, e1);
        assertEq(MockDec(t0).balanceOf(bob), HUGE6 + e0);
        assertEq(MockDec(t1).balanceOf(bob), HUGE6 + e1);
        assertEq(p.reserve0(), 1_000e6 - e0);
        assertEq(p.totalSupply(), supply - liq / 2);
    }

    function test_Burn_RevertsWithoutSharesOrRecipient() public {
        _seedP(1_000e6, 1_000e6);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.burn(bob);
        vm.expectRevert(ArcStablePair.InvalidRecipient.selector);
        p.burn(address(0));
        ArcStablePair fresh = _mkStable(address(a6), address(c6), 5);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        fresh.burn(bob);
    }

    function test_Burn_RevertsWhenPayoutRoundsToZero() public {
        _seedP(1_000e6, 1_000e6);
        // 1 raw share against supply ~1e9 and 1e9 reserves pays out exactly 1; use a donation to skew:
        // burning 1 share of a pool where reserve*1/supply < 1 needs reserve < supply.
        ArcStablePair q = _mkStable(address(a6), address(d18), 5);
        // 6-dec side tiny vs 18-dec side => supply ~ sqrt(product) >> 6-dec reserve
        _seed(address(q), address(a6), 2_000_000, address(d18), 1e24, lp);
        vm.prank(lp);
        q.transfer(address(q), 1);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        q.burn(bob);
    }

    // ---------------------------------------------------------- swap

    function test_Swap_ExactQuoteSucceedsAndEmits() public {
        _seedP(1_000_000e6, 1_000_000e6);
        uint256 amtIn = 10_000e6;
        uint256 out = p.getAmountOut(amtIn, t0);
        MockDec(t0).mint(address(p), amtIn);
        vm.expectEmit(true, true, false, true, address(p));
        emit ArcStablePair.Swap(address(this), amtIn, 0, 0, out, bob);
        p.swap(0, out, bob);
        assertEq(MockDec(t1).balanceOf(bob), HUGE6 + out);
        assertEq(p.reserve0(), 1_000_000e6 + amtIn);
        assertEq(p.reserve1(), 1_000_000e6 - out);
    }

    function test_Swap_BothDirections() public {
        _seedP(1_000_000e6, 1_000_000e6);
        uint256 o1 = _swapIn(address(p), t1, 5_000e6, bob);
        assertEq(MockDec(t0).balanceOf(bob), HUGE6 + o1);
        uint256 o2 = _swapIn(address(p), t0, 5_000e6, bob);
        assertEq(MockDec(t1).balanceOf(bob), HUGE6 + o2);
    }

    function test_Swap_QuotePlusTwoRevertsAndPlusOneIsAtEdge() public {
        _seedP(1_000_000e6, 1_000_000e6);
        uint256 amtIn = 1_000e6;
        uint256 out = p.getAmountOut(amtIn, t0);
        uint256 snap = vm.snapshotState();
        MockDec(t0).mint(address(p), amtIn);
        vm.expectRevert(ArcStablePair.InvariantViolation.selector);
        p.swap(0, out + 2, bob);
        vm.revertToState(snap);
        // out + 1 may be accepted (quote is rounded down by 1 wei) - never more
        MockDec(t0).mint(address(p), amtIn);
        try p.swap(0, out + 1, bob) {} catch (bytes memory err) {
            assertEq(bytes4(err), ArcStablePair.InvariantViolation.selector);
        }
    }

    function test_Swap_RevertsZeroOutputs() public {
        _seedP(1_000e6, 1_000e6);
        MockDec(t0).mint(address(p), 10e6);
        vm.expectRevert(ArcStablePair.InsufficientInput.selector);
        p.swap(0, 0, bob);
    }

    function test_Swap_RevertsOutputAtOrAboveReserve() public {
        _seedP(1_000e6, 1_000e6);
        MockDec(t0).mint(address(p), 1_000_000e6);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.swap(0, 1_000e6, bob);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.swap(1_000e6, 0, bob);
    }

    function test_Swap_RevertsWithNoInput() public {
        _seedP(1_000e6, 1_000e6);
        vm.expectRevert(ArcStablePair.InsufficientInput.selector);
        p.swap(0, 1, bob);
    }

    function test_Swap_RevertsUnderpaid() public {
        _seedP(1_000_000e6, 1_000_000e6);
        uint256 out = p.getAmountOut(10_000e6, t0);
        MockDec(t0).mint(address(p), 10_000e6 - 100e6);
        vm.expectRevert(ArcStablePair.InvariantViolation.selector);
        p.swap(0, out, bob);
    }

    function test_Swap_RevertsInvalidRecipient() public {
        _seedP(1_000e6, 1_000e6);
        MockDec(t0).mint(address(p), 10e6);
        address[4] memory bad = [address(0), address(p), t0, t1];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(ArcStablePair.InvalidRecipient.selector);
            p.swap(0, 1e6, bad[i]);
        }
    }

    function test_Swap_BeforeFirstMintReverts() public {
        MockDec(t0).mint(address(p), 10e6);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.swap(0, 1, bob);
    }

    // ---------------------------------------------------------- getAmountOut

    function test_GetAmountOut_RevertsPaths() public {
        vm.expectRevert(ArcStablePair.InvalidToken.selector);
        p.getAmountOut(1e6, address(c6));
        vm.expectRevert(ArcStablePair.InsufficientInput.selector);
        p.getAmountOut(0, t0);
        vm.expectRevert(ArcStablePair.InsufficientLiquidity.selector);
        p.getAmountOut(1e6, t0);
    }

    function test_GetAmountOut_RevertsReserveOverflow() public {
        _seedP(1_000e6, 1_000e6);
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        p.getAmountOut(type(uint112).max, t0); // exceeds uint112 storage
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        p.getAmountOut(1e20, t0); // within uint112 but beyond the 1e32 normalized bound
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        p.getAmountOut(type(uint256).max, t0);
    }

    // ---------------------------------------------------------- skim / sync

    function test_Skim_BeforeFirstMint_MatchesArcPair() public {
        MockDec(t0).mint(address(p), 5e6);
        MockDec(t1).mint(address(p), 7e6);
        MockDec(t0).mint(address(cp), 5e6);
        MockDec(t1).mint(address(cp), 7e6);
        p.skim(bob);
        cp.skim(alice);
        assertEq(MockDec(t0).balanceOf(bob), HUGE6 + 5e6);
        assertEq(MockDec(t1).balanceOf(bob), HUGE6 + 7e6);
        assertEq(MockDec(t0).balanceOf(alice), HUGE6 + 5e6);
        assertEq(p.reserve0(), 0);
        assertEq(cp.reserve0(), 0);
    }

    function test_Skim_AfterMint_LeavesReservesUnchanged() public {
        _seedP(1_000e6, 1_000e6);
        MockDec(t0).mint(address(p), 3e6);
        p.skim(bob);
        assertEq(MockDec(t0).balanceOf(bob), HUGE6 + 3e6);
        assertEq(p.reserve0(), 1_000e6);
        assertEq(p.reserve1(), 1_000e6);
    }

    function test_Skim_RevertsInvalidRecipient() public {
        vm.expectRevert(ArcStablePair.InvalidRecipient.selector);
        p.skim(address(0));
        vm.expectRevert(ArcStablePair.InvalidRecipient.selector);
        p.skim(t0);
    }

    function test_Sync_BeforeFirstMint_RevertsLikeArcPair() public {
        MockDec(t0).mint(address(p), 5e6);
        vm.expectRevert(ArcStablePair.UninitializedPair.selector);
        p.sync();
        MockDec(t0).mint(address(cp), 5e6);
        vm.expectRevert(ArcPair.UninitializedPair.selector);
        cp.sync();
    }

    function test_Sync_AfterMint_AbsorbsDonation() public {
        _seedP(1_000e6, 1_000e6);
        MockDec(t0).mint(address(p), 50e6);
        _seed(address(cp), t0, 1_000e6, t1, 1_000e6, lp);
        MockDec(t0).mint(address(cp), 50e6);
        vm.expectEmit(true, false, false, true, address(p));
        emit ArcStablePair.Sync(uint112(1_050e6), uint112(1_000e6));
        p.sync();
        assertEq(p.reserve0(), 1_050e6);
        cp.sync();
        assertEq(cp.reserve0(), 1_050e6);
    }

    function test_Sync_RevertsReserveOverflow() public {
        _seedP(1_000e6, 1_000e6);
        MockDec(t0).mint(address(p), 1e20);
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        p.sync();
    }
}
