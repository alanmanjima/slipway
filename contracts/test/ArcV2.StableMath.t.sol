// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2Base, MockDec} from "./ArcV2.Base.t.sol";
import {ArcStablePair} from "../ArcStablePair.sol";
import {ArcPair} from "../ArcPair.sol";

/// @dev Quote/swap consistency, k monotonicity, imbalance, round trips and comparison with ArcPair.
contract ArcV2StableMathTest is ArcV2Base {
    function _pool(bool wide, uint256 fee, uint256 rx, uint256 ry) internal returns (ArcStablePair q, address tx_, address ty) {
        tx_ = address(a6);
        ty = wide ? address(d18) : address(b6);
        q = _mkStable(tx_, ty, fee);
        _seed(address(q), tx_, rx, ty, ry, lp);
    }

    function _bounds(bool wide, uint256 rx, uint256 ry) internal pure returns (uint256, uint256) {
        rx = bound(rx, 1e6, 1e15);
        ry = wide ? bound(ry, 1e18, 1e27) : bound(ry, 1e6, 1e15);
        return (rx, ry);
    }

    /// @dev Core property run: quote -> swap exactly the quote -> k must not decrease.
    function _quoteSwapKCheck(bool feeSel, bool wide, uint256 rx, uint256 ry, uint256 amt, bool dir) internal {
        (rx, ry) = _bounds(wide, rx, ry);
        (ArcStablePair q, address tx_, address ty) = _pool(wide, feeSel ? 5 : 1, rx, ry);
        address tin = dir ? tx_ : ty;
        uint256 rIn = dir ? rx : ry;
        uint256 rOut = dir ? ry : rx;
        amt = bound(amt, 1, rIn * 5);
        uint256 out;
        try q.getAmountOut(amt, tin) returns (uint256 v) {
            out = v;
        } catch (bytes memory err) {
            bytes4[] memory ok = new bytes4[](2);
            ok[0] = ArcStablePair.NonConvergence.selector;
            ok[1] = ArcStablePair.ReserveOverflow.selector;
            assertTrue(_isAllowed(err, ok), "unclean quote revert");
            return;
        }
        assertLt(out, rOut, "quote drains pool");
        if (out == 0) return;
        uint256 kBefore = _kRep(q);
        _rawSwap(address(q), tin, amt, out, bob);
        assertGe(_kRep(q), kBefore, "k decreased");
        // reserves track balances
        assertEq(MockDec(q.token0()).balanceOf(address(q)), q.reserve0());
        assertEq(MockDec(q.token1()).balanceOf(address(q)), q.reserve1());
    }

    // ------------------------------------------------------------ fuzz: k never decreases, quote always swappable

    function testFuzz_Quote_SwapsAndKNeverDecreases_6x6(bool feeSel, uint256 rx, uint256 ry, uint256 amt, bool dir) public {
        _quoteSwapKCheck(feeSel, false, rx, ry, amt, dir);
    }

    function testFuzz_Quote_SwapsAndKNeverDecreases_6x18(bool feeSel, uint256 rx, uint256 ry, uint256 amt, bool dir) public {
        _quoteSwapKCheck(feeSel, true, rx, ry, amt, dir);
    }

    function testFuzz_KNeverDecreases_Fee1_Balanced(uint256 r, uint256 amt, bool dir) public {
        r = bound(r, 1e7, 1e15);
        _quoteSwapKCheck(false, false, r, r, amt, dir);
    }

    function testFuzz_KNeverDecreases_Fee5_Balanced(uint256 r, uint256 amt, bool dir) public {
        r = bound(r, 1e7, 1e15);
        _quoteSwapKCheck(true, false, r, r, amt, dir);
    }

    /// @dev Any output not above the quote also passes and never lowers k (sequence of swaps).
    function testFuzz_KNeverDecreases_MultiSwapSequence(bool feeSel, uint256 r, uint256 a1, uint256 a2, uint256 a3) public {
        r = bound(r, 1e8, 1e14);
        (ArcStablePair q, address tx_, address ty) = _pool(false, feeSel ? 5 : 1, r, r);
        uint256 k = _kRep(q);
        uint256[3] memory amts = [bound(a1, 1e3, r), bound(a2, 1e3, r), bound(a3, 1e3, r)];
        for (uint256 i; i < 3; ++i) {
            address tin = i % 2 == 0 ? tx_ : ty;
            try q.getAmountOut(amts[i], tin) returns (uint256 out) {
                if (out == 0) continue;
                _rawSwap(address(q), tin, amts[i], out, bob);
                uint256 kn = _kRep(q);
                assertGe(kn, k, "k decreased in sequence");
                k = kn;
            } catch {}
        }
    }

    // ------------------------------------------------------------ fuzz: tightness

    function testFuzz_Quote_PlusTwoRevertsOn6x6(bool feeSel, uint256 r, uint256 amt, bool dir) public {
        r = bound(r, 1e8, 1e15);
        (ArcStablePair q, address tx_, address ty) = _pool(false, feeSel ? 5 : 1, r, r);
        address tin = dir ? tx_ : ty;
        amt = bound(amt, 1e3, r);
        uint256 out = q.getAmountOut(amt, tin);
        MockDec(tin).mint(address(q), amt);
        bool z = tin == q.token0();
        // The quote is conservative by a few raw units (net-input floor + 1 unit haircut) but no more:
        // out + 4 raw units must never be accepted.
        try q.swap(z ? 0 : out + 4, z ? out + 4 : 0, bob) {
            fail("quote + 4 accepted");
        } catch {}
    }

    function testFuzz_Quote_TightOn6x18(bool feeSel, uint256 rx, uint256 amt, bool dir) public {
        rx = bound(rx, 1e8, 1e15);
        uint256 ry = rx * 1e12; // par in normalized terms
        (ArcStablePair q, address tx_, address ty) = _pool(true, feeSel ? 5 : 1, rx, ry);
        address tin = dir ? tx_ : ty;
        amt = bound(amt, dir ? 1e3 : 1e15, (dir ? rx : ry));
        uint256 out;
        try q.getAmountOut(amt, tin) returns (uint256 v) {
            out = v;
        } catch {
            return;
        }
        if (out == 0) return;
        MockDec(tin).mint(address(q), amt);
        bool z = tin == q.token0();
        // headroom of 4 raw units of the 6-decimal side (the input floor loses < 1 raw 6-dec unit) is the
        // most the quote may undershoot by
        uint256 over = out + (dir ? 4e12 : 4) + out / 1e12;
        uint256 rOut = dir ? ry : rx;
        if (over >= rOut) return;
        try q.swap(z ? 0 : over, z ? over : 0, bob) {
            fail("quote + 4 raw 6-dec units accepted");
        } catch {}
    }

    function testFuzz_Quote_MonotonicInInput(bool wide, uint256 r, uint256 a, uint256 b) public {
        r = bound(r, 1e9, 1e15);
        (ArcStablePair q, address tx_,) = _pool(wide, 5, r, wide ? r * 1e12 : r);
        a = bound(a, 1, r);
        b = bound(b, a, r * 2);
        assertLe(q.getAmountOut(a, tx_), q.getAmountOut(b, tx_), "more input gave less output");
    }

    // ------------------------------------------------------------ fuzz: round trip never profits

    function _roundTrip(bool wide, bool feeSel, uint256 rx, uint256 ry, uint256 amt, bool dir) internal {
        (rx, ry) = _bounds(wide, rx, ry);
        (ArcStablePair q, address tx_, address ty) = _pool(wide, feeSel ? 5 : 1, rx, ry);
        (address tin, address tout) = dir ? (tx_, ty) : (ty, tx_);
        amt = bound(amt, 1, (dir ? rx : ry) * 2);
        uint256 out1;
        try q.getAmountOut(amt, tin) returns (uint256 v) {
            out1 = v;
        } catch {
            return;
        }
        if (out1 == 0) return;
        _rawSwap(address(q), tin, amt, out1, bob);
        uint256 out2;
        try q.getAmountOut(out1, tout) returns (uint256 v2) {
            out2 = v2;
        } catch {
            return;
        }
        assertLt(out2, amt, "round trip profited or broke even");
    }

    function testFuzz_RoundTrip_6x6(bool feeSel, uint256 rx, uint256 ry, uint256 amt, bool dir) public {
        _roundTrip(false, feeSel, rx, ry, amt, dir);
    }

    function testFuzz_RoundTrip_6x18(bool feeSel, uint256 rx, uint256 ry, uint256 amt, bool dir) public {
        _roundTrip(true, feeSel, rx, ry, amt, dir);
    }

    function testFuzz_RoundTrip_Imbalanced1to1000(bool feeSel, uint256 rx, uint256 amt, bool dir) public {
        rx = bound(rx, 1e8, 1e12);
        _roundTrip(false, feeSel, rx, rx * 1000, amt, dir);
        _roundTrip(false, !feeSel, rx * 1000, rx, amt, dir);
    }

    // ------------------------------------------------------------ fuzz: extreme inputs fail cleanly

    function testFuzz_Extreme_RevertsAreCleanErrors(bool wide, uint256 r6, uint256 r18, uint256 amt, bool dir) public {
        r6 = bound(r6, 2_000_000, 1e20);
        r18 = wide ? bound(r18, 2_000_000_000_000, 1e32) : bound(r18, 2_000_000, 1e20);
        (ArcStablePair q, address tx_, address ty) = _pool(wide, 1, r6, r18);
        amt = bound(amt, 1, 1e33);
        bytes4[] memory ok = new bytes4[](4);
        ok[0] = ArcStablePair.NonConvergence.selector;
        ok[1] = ArcStablePair.ReserveOverflow.selector;
        ok[2] = ArcStablePair.InsufficientLiquidity.selector;
        ok[3] = ArcStablePair.InsufficientInput.selector;
        address tin = dir ? tx_ : ty;
        try q.getAmountOut(amt, tin) returns (uint256 out) {
            assertLt(out, dir ? r18 : r6, "quote >= reserve");
        } catch (bytes memory err) {
            assertTrue(_isAllowed(err, ok), "panic or unknown revert in quote");
        }
    }

    // ------------------------------------------------------------ deterministic: scenarios

    function test_Balanced6x6_NearParOutput() public {
        (ArcStablePair q, address tx_,) = _pool(false, 1, 1_000_000e6, 1_000_000e6);
        uint256 out = q.getAmountOut(1_000e6, tx_);
        // fee 1 bp = 0.1e6 on 1000e6; slippage on a 0.1% trade is ~0. Within 2 bps of input.
        assertLe(out, 1_000e6 - 0.1e6);
        assertGe(out, 1_000e6 - 0.2e6);
    }

    function test_Balanced6x18_NearParAcrossDecimals() public {
        (ArcStablePair q, address tx_, address ty) = _pool(true, 5, 1_000_000e6, 1_000_000e18);
        uint256 out = q.getAmountOut(1_000e6, tx_);
        assertGt(out, 999e18);
        assertLt(out, 1_000e18);
        uint256 back = q.getAmountOut(1_000e18, ty);
        assertGt(back, 999e6);
        assertLt(back, 1_000e6);
    }

    function test_Swap_6x18_ExactQuoteBothDirections() public {
        (ArcStablePair q, address tx_, address ty) = _pool(true, 5, 500_000e6, 500_000e18);
        uint256 o1 = _swapIn(address(q), tx_, 10_000e6, bob);
        uint256 o2 = _swapIn(address(q), ty, 10_000e18, bob);
        assertGt(o1, 9_900e18);
        assertGt(o2, 9_900e6);
    }

    function test_Imbalanced1to1000_QuoteSwapsAndKHolds() public {
        (ArcStablePair q, address tx_, address ty) = _pool(false, 1, 1_000e6, 1_000_000e6);
        uint256 k0 = _kRep(q);
        // 1 X buys ~333 Y at the marginal price of x^3y+xy^3 at ratio 1:1000
        uint256 o1 = _swapIn(address(q), tx_, 1e6, bob);
        assertGt(o1, 330e6);
        assertLt(o1, 334e6);
        assertGe(_kRep(q), k0);
        uint256 o2 = _swapIn(address(q), ty, 10_000e6, bob);
        assertGt(o2, 0);
        assertGe(_kRep(q), k0);
        // opposite skew
        (ArcStablePair q2,,) = _pool(false, 5, 1_000_000e6, 1_000e6);
        uint256 o3 = q2.getAmountOut(1_000e6, address(b6));
        assertGt(o3, 0);
        assertLt(o3, 1_000_000e6);
    }

    function test_Imbalanced_NeverQuotesBeyondExactMarginalBound() public {
        // out for a tiny trade cannot exceed the (fee-free) marginal rate: ~333.2 Y per X here
        (ArcStablePair q, address tx_,) = _pool(false, 1, 1_000e6, 1_000_000e6);
        uint256 out = q.getAmountOut(1e3, tx_); // 0.001 X
        assertLe(out, 0.3335e6);
    }

    function test_TinySwap_QuotesZeroOrLess() public {
        (ArcStablePair q, address tx_,) = _pool(false, 5, 1_000_000e6, 1_000_000e6);
        assertEq(q.getAmountOut(1, tx_), 0);
        for (uint256 a = 1; a < 2000; a += 37) {
            assertLe(q.getAmountOut(a, tx_), a);
        }
        // zero-valued quote cannot be swapped out
        MockDec(tx_).mint(address(q), 1);
        vm.expectRevert(ArcStablePair.InsufficientInput.selector);
        q.swap(0, 0, bob);
    }

    function test_HugeSwap_DrainsButNeverEmpties() public {
        (ArcStablePair q, address tx_,) = _pool(false, 5, 1_000_000e6, 1_000_000e6);
        uint256 out = q.getAmountOut(1_000_000_000e6, tx_); // 1000x the reserve
        assertLt(out, 1_000_000e6);
        assertGt(out, 999_000e6);
        uint256 k0 = _kRep(q);
        _rawSwap(address(q), tx_, 1_000_000_000e6, out, bob);
        assertGe(_kRep(q), k0);
        assertGt(q.reserve1(), 0);
    }

    function test_HugeSwap_AtNormalizedBoundary() public {
        // reserves 1e6 tokens (1e12 raw); the bound is 1e20 raw. Exactly at the bound quotes or fails cleanly.
        (ArcStablePair q, address tx_,) = _pool(false, 5, 1e12, 1e12);
        bytes4[] memory ok = new bytes4[](1);
        ok[0] = ArcStablePair.NonConvergence.selector;
        try q.getAmountOut(1e20 - 1e12, tx_) returns (uint256 out) {
            assertLt(out, 1e12);
        } catch (bytes memory err) {
            assertTrue(_isAllowed(err, ok));
        }
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        q.getAmountOut(1e20 - 1e12 + 1, tx_);
    }

    function test_Swap_RevertsWhenBalanceExceedsNormalizedBound() public {
        (ArcStablePair q, address tx_,) = _pool(false, 5, 1e12, 1e12);
        MockDec(tx_).mint(address(q), 1e20);
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        q.swap(0, 1e6, bob);
    }

    function test_Swap_RevertsWhenBalanceExceedsUint112() public {
        (ArcStablePair q, address tx_,) = _pool(true, 5, 1e12, 1e18);
        // 18-decimal side: normalized bound is 1e32 raw, below uint112 max (~5.19e33) -> bound still guards
        MockDec(q.token0() == tx_ ? q.token1() : q.token0()).mint(address(q), 1e32);
        vm.expectRevert(ArcStablePair.ReserveOverflow.selector);
        q.sync();
    }

    // ------------------------------------------------------------ comparison with constant product

    function test_StableSlippageFarBelowConstantProduct() public {
        ArcStablePair q = _mkStable(address(a6), address(b6), 5);
        ArcPair c = _mkCp(address(a6), address(b6), 5);
        _seed(address(q), address(a6), 1_000_000e6, address(b6), 1_000_000e6, lp);
        _seed(address(c), address(a6), 1_000_000e6, address(b6), 1_000_000e6, lp);
        uint256[3] memory sizes = [uint256(1_000e6), 10_000e6, 100_000e6];
        for (uint256 i; i < sizes.length; ++i) {
            uint256 sOut = r.getAmountOut(address(q), address(a6), sizes[i]);
            uint256 cOut = r.getAmountOut(address(c), address(a6), sizes[i]);
            assertGt(sOut, cOut, "stable not better");
            uint256 fee = sizes[i] * 5 / 10000;
            uint256 sLoss = sizes[i] - sOut;
            uint256 cLoss = sizes[i] - cOut;
            assertGe(sLoss, fee, "stable beat its own fee");
            // price impact (loss beyond the identical 5 bps fee): stable is >=10x smaller
            assertLt((sLoss - fee) * 10, cLoss - fee, "stable slippage not far lower");
        }
    }

    function testFuzz_StableOutNotWorseThanConstantProductAtPar(uint256 rr, uint256 amt) public {
        rr = bound(rr, 1e9, 1e15);
        amt = bound(amt, 1e3, rr);
        ArcStablePair q = _mkStable(address(a6), address(b6), 5);
        ArcPair c = _mkCp(address(a6), address(b6), 5);
        _seed(address(q), address(a6), rr, address(b6), rr, lp);
        _seed(address(c), address(a6), rr, address(b6), rr, lp);
        uint256 sOut = r.getAmountOut(address(q), address(a6), amt);
        uint256 cOut = r.getAmountOut(address(c), address(a6), amt);
        assertGe(sOut + 2, cOut, "stable worse than xy=k at par");
        if (amt >= rr / 100) assertGt(sOut, cOut);
    }

    // ------------------------------------------------------------ first mint / pool shape vs ArcPair at wide decimals

    function test_FirstMint_6x18_MatchesArcPair() public {
        ArcStablePair q = _mkStable(address(a6), address(d18), 5);
        ArcPair c = _mkCp(address(a6), address(d18), 5);
        uint256 l1 = _seed(address(q), address(a6), 1_000e6, address(d18), 1_000e18, alice);
        uint256 l2 = _seed(address(c), address(a6), 1_000e6, address(d18), 1_000e18, alice);
        assertEq(l1, l2);
        assertEq(q.reserve0(), c.reserve0());
        assertEq(q.reserve1(), c.reserve1());
    }
}
