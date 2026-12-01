// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcTestBase} from "./Arc.Base.t.sol";
import {ArcPair} from "../ArcPair.sol";
import {MemeToken} from "../MemeToken.sol";
import {ArcLaunchpad} from "../ArcLaunchpad.sol";

contract ArcLaunchpadGraduationTest is ArcTestBase {
    address internal token;
    ArcPair internal pair;

    // Clamped gross for a final buy from a fresh curve: needed + ceil((needed-1)/99)
    uint256 internal constant NEEDED = TARGET; // END_VU - START_VU
    uint256 internal constant GROSS = NEEDED + (NEEDED - 1) / 99;

    function setUp() public override {
        super.setUp();
        token = _create(creator, 0);
        pair = ArcPair(_curve(token).pair);
    }

    function _reserves() internal view returns (uint256 rUsdc, uint256 rTok) {
        (rUsdc, rTok) = pair.token0() == address(usdc) ? (pair.reserve0(), pair.reserve1()) : (pair.reserve1(), pair.reserve0());
    }

    function test_Clamp_GrossIsMinimalAndFeeIsOnePercent() public view {
        (, uint256 fee, uint256 used) = launchpad.quoteBuy(token, FUNDS);
        assertEq(used, GROSS);
        assertEq(fee, used - NEEDED);
        assertEq(used - used / 100, NEEDED, "net after 1% fee equals needed");
        assertEq(fee, used / 100, "fee equals floor(1%) of the gross");
        // one unit less must NOT graduate
        (,, uint256 usedLess) = launchpad.quoteBuy(token, used - 1);
        assertEq(usedLess, used - 1, "gross-1 is unclamped");
    }

    function test_FinalBuy_OvershootPullsOnlyNeededAndGraduates() public {
        uint256 aliceBefore = usdc.balanceOf(alice);
        (uint256 qOut,, uint256 qUsed) = launchpad.quoteBuy(token, FUNDS);

        vm.expectEmit(true, true, false, true, address(launchpad));
        emit ArcLaunchpad.Graduated(token, address(pair), TARGET, 160_000_000e18);
        vm.prank(alice);
        uint256 out = launchpad.buy(token, FUNDS, qOut);

        assertEq(out, qOut);
        assertEq(out, 800_000_000e18, "buyer receives the whole curve supply");
        assertEq(aliceBefore - usdc.balanceOf(alice), qUsed, "pulled only the gross needed");
        assertEq(qUsed, GROSS);
        assertLt(qUsed, FUNDS);

        ArcLaunchpad.Curve memory c = _curve(token);
        assertTrue(c.graduated);
        assertEq(c.realUsdc, 0);
        assertEq(c.virtualUsdc, END_VU);
        assertEq(c.virtualTokens, 200_000_000e18);
        assertEq(launchpad.progressBps(token), 10000);
        assertTrue(MemeToken(token).graduated());
        assertEq(launchpad.creatorFees(creator), GROSS - NEEDED);
        // launchpad retains only creator fees
        assertEq(usdc.balanceOf(address(launchpad)), GROSS - NEEDED);
    }

    function test_Graduation_LpMintedToDeadAndPoolPriceMatchesCurve() public {
        _graduate(alice, token);
        ArcLaunchpad.Curve memory c = _curve(token);
        (uint256 rUsdc, uint256 rTok) = _reserves();

        assertEq(rUsdc, TARGET);
        assertEq(rTok, 160_000_000e18);
        // pool price (rUsdc / rTok) == last curve price (vu / vt)  <=> cross products equal
        assertEq(rUsdc * c.virtualTokens, c.virtualUsdc * rTok, "pool price equals last curve price");
        // pool actually holds the balances
        assertEq(usdc.balanceOf(address(pair)), rUsdc);
        assertEq(MemeToken(token).balanceOf(address(pair)), rTok);

        // all LP (incl. MINIMUM_LIQUIDITY) is held by 0xdead, none by launchpad/creator
        assertGt(pair.totalSupply(), 0);
        assertEq(pair.balanceOf(DEAD), pair.totalSupply(), "LP locked at 0xdead");
        assertEq(pair.balanceOf(address(launchpad)), 0);
        assertEq(pair.balanceOf(creator), 0);
        assertEq(pair.balanceOf(alice), 0);
    }

    function test_Graduation_LeftoverTokensBurned() public {
        _graduate(alice, token);
        MemeToken m = MemeToken(token);
        assertEq(m.balanceOf(address(launchpad)), 0, "launchpad keeps no tokens");
        // 1B - 800M (buyer) - 160M (pool) = 40M burned
        assertEq(m.totalSupply(), 960_000_000e18);
        assertEq(m.balanceOf(alice) + m.balanceOf(address(pair)), m.totalSupply());
    }

    function test_Graduation_BuyAndSellRevertAfterwards() public {
        _graduate(alice, token);
        vm.startPrank(bob);
        vm.expectRevert(ArcLaunchpad.AlreadyGraduated.selector);
        launchpad.buy(token, 1e6, 0);
        vm.stopPrank();

        vm.startPrank(alice);
        MemeToken(token).approve(address(launchpad), 1e18);
        vm.expectRevert(ArcLaunchpad.AlreadyGraduated.selector);
        launchpad.sell(token, 1e18, 0);
        vm.stopPrank();

        vm.expectRevert(ArcLaunchpad.AlreadyGraduated.selector);
        launchpad.quoteBuy(token, 1e6);
        vm.expectRevert(ArcLaunchpad.AlreadyGraduated.selector);
        launchpad.quoteSell(token, 1e18);
    }

    function test_Graduation_TransfersToPairAllowedAfterwards() public {
        _graduate(alice, token);
        vm.prank(alice);
        assertTrue(MemeToken(token).transfer(address(pair), 1e18));
        assertEq(MemeToken(token).balanceOf(address(pair)), 160_000_000e18 + 1e18);
    }

    function test_Graduation_TransferToPairRevertsRightBeforeGraduation() public {
        _buy(alice, token, 39_000e6); // nearly there, not graduated
        assertFalse(_curve(token).graduated);
        vm.prank(alice);
        vm.expectRevert(MemeToken.PairLocked.selector);
        MemeToken(token).transfer(address(pair), 1e18);
    }

    function test_Graduation_PoolTradableAndQuotesNearCurvePrice() public {
        _graduate(alice, token);
        // alice swaps 1 USDC for tokens through the router
        vm.startPrank(alice);
        MemeToken(token).approve(address(router), type(uint256).max);
        vm.stopPrank();
        uint256 expected = router.getAmountOut(address(pair), address(usdc), 1e6);
        vm.prank(alice);
        uint256 out = router.swapExactIn(address(pair), address(usdc), 1e6, expected, bob, block.timestamp);
        assertEq(MemeToken(token).balanceOf(bob), out);
        // spot ~ 4000 tokens per USDC; minus 0.3% fee
        assertApproxEqRel(out, 4000e18 * 997 / 1000, 1e15);
    }

    function test_Graduation_ExactGrossGraduatesAndGrossMinusOneDoesNot() public {
        uint256 snap = vm.snapshotState();
        _buy(alice, token, GROSS - 1);
        assertFalse(_curve(token).graduated, "gross-1 does not graduate");
        assertEq(_curve(token).realUsdc, NEEDED - 1);
        vm.revertToState(snap);

        uint256 aliceBefore = usdc.balanceOf(alice);
        _buy(alice, token, GROSS);
        assertTrue(_curve(token).graduated);
        assertEq(aliceBefore - usdc.balanceOf(alice), GROSS);
    }

    function test_Graduation_AfterMixedBuysAndSells() public {
        uint256 g1 = _buy(alice, token, 10_000e6);
        _buy(bob, token, 5_000e6);
        _sell(alice, token, g1 / 3);
        uint256 realBefore = _curve(token).realUsdc;
        (,, uint256 used) = launchpad.quoteBuy(token, FUNDS);
        uint256 bobBefore = usdc.balanceOf(bob);
        _buy(bob, token, FUNDS);

        assertTrue(_curve(token).graduated);
        assertLt(bobBefore - usdc.balanceOf(bob), FUNDS);
        assertEq(bobBefore - usdc.balanceOf(bob), used);
        (uint256 rUsdc, uint256 rTok) = _reserves();
        ArcLaunchpad.Curve memory c = _curve(token);
        assertEq(c.virtualUsdc, END_VU);
        assertEq(rUsdc, TARGET, "pool gets full target USDC regardless of path");
        assertLe(c.virtualTokens * rUsdc, c.virtualUsdc * rTok + c.virtualUsdc, "price match within 1 wei of token rounding");
        assertGe(c.virtualTokens * rUsdc + c.virtualUsdc, c.virtualUsdc * rTok);
        assertEq(MemeToken(token).balanceOf(address(launchpad)), 0);
        assertGt(realBefore, 0);
        assertEq(usdc.balanceOf(address(launchpad)), launchpad.creatorFees(creator));
    }

    function test_Graduation_InitialBuyCanGraduateInCreateToken() public {
        vm.prank(alice);
        address t = launchpad.createToken("Big", "BIG", "", FUNDS, 0);
        assertTrue(_curve(t).graduated);
        assertEq(usdc.balanceOf(alice), FUNDS - GROSS);
        assertEq(MemeToken(t).balanceOf(alice), 800_000_000e18);
        ArcPair p = ArcPair(_curve(t).pair);
        assertGt(p.totalSupply(), 0);
        assertEq(p.balanceOf(DEAD), p.totalSupply());
        assertTrue(MemeToken(t).graduated());
    }

    function test_FinalBuy_SlippageRevertsAndLeavesNoState() public {
        (uint256 qOut,,) = launchpad.quoteBuy(token, FUNDS);
        vm.prank(alice);
        vm.expectRevert(ArcLaunchpad.Slippage.selector);
        launchpad.buy(token, FUNDS, qOut + 1);
        assertFalse(_curve(token).graduated);
        assertFalse(MemeToken(token).graduated());
        assertEq(pair.totalSupply(), 0);
    }

    function test_Graduation_DonationAfterCreateIsSkimmedToCreator() public {
        usdc.mint(address(pair), 123e6); // griefer donates USDC directly to the (locked) pair
        _graduate(alice, token);
        (uint256 rUsdc,) = _reserves();
        assertEq(rUsdc, TARGET);
        assertEq(launchpad.creatorFees(creator), (GROSS - NEEDED) + 123e6);
        assertEq(usdc.balanceOf(address(launchpad)), (GROSS - NEEDED) + 123e6);
        vm.prank(creator);
        launchpad.claimCreatorFees();
        assertEq(usdc.balanceOf(address(launchpad)), 0, "everything accounted for");
    }

    function test_Graduation_NoStrandedDust() public {
        _graduate(alice, token);
        // launchpad holds neither tokens nor USDC beyond creator fees
        assertEq(MemeToken(token).balanceOf(address(launchpad)), 0);
        vm.prank(creator);
        launchpad.claimCreatorFees();
        assertEq(usdc.balanceOf(address(launchpad)), 0);
    }

    /// @dev Pool token ordering depends on the (CREATE-derived) token address vs USDC; exercise both orderings.
    function test_Graduation_WorksForBothTokenOrderings() public {
        uint256 usdcIsToken0;
        uint256 usdcIsToken1;
        for (uint256 i; i < 12; ++i) {
            address t = _create(creator, 0);
            ArcPair p = ArcPair(_curve(t).pair);
            if (p.token0() == address(usdc)) ++usdcIsToken0; else ++usdcIsToken1;
            _graduate(alice, t);
            (uint256 rU, uint256 rT) = p.token0() == address(usdc) ? (p.reserve0(), p.reserve1()) : (p.reserve1(), p.reserve0());
            assertEq(rU, TARGET);
            assertEq(rT, 160_000_000e18);
            assertEq(p.balanceOf(DEAD), p.totalSupply());
        }
        assertGt(usdcIsToken0, 0, "ordering A exercised");
        assertGt(usdcIsToken1, 0, "ordering B exercised");
    }

    function testFuzz_FinalBuyPullsAtMostInputAndAlwaysGraduates(uint256 pre, uint256 extra) public {
        pre = bound(pre, 0, 38_000e6);
        extra = bound(extra, 0, 1_000_000e6);
        if (pre != 0) _buy(bob, token, pre);
        ArcLaunchpad.Curve memory c0 = _curve(token);
        uint256 needed = END_VU - c0.virtualUsdc;
        uint256 gross = needed + (needed - 1) / 99;
        uint256 amt = gross + extra;
        uint256 before = usdc.balanceOf(alice);
        _buy(alice, token, amt);
        assertEq(before - usdc.balanceOf(alice), gross, "only the minimal gross is pulled");
        assertTrue(_curve(token).graduated);
        (uint256 rUsdc, uint256 rTok) = _reserves();
        assertEq(rUsdc, TARGET);
        assertEq(pair.balanceOf(DEAD), pair.totalSupply());
        assertEq(MemeToken(token).balanceOf(address(launchpad)), 0);
        assertEq(MemeToken(token).balanceOf(address(pair)), rTok);
    }
}
