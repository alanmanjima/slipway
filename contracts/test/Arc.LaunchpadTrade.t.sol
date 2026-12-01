// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcTestBase} from "./Arc.Base.t.sol";
import {MemeToken} from "../MemeToken.sol";
import {ArcLaunchpad} from "../ArcLaunchpad.sol";

contract ArcLaunchpadTradeTest is ArcTestBase {
    address internal token;

    function setUp() public override {
        super.setUp();
        token = _create(creator, 0);
    }

    function _conserved() internal view {
        ArcLaunchpad.Curve memory c = _curve(token);
        assertEq(usdc.balanceOf(address(launchpad)), c.realUsdc + launchpad.creatorFees(creator), "usdc conservation");
        assertEq(c.realUsdc, c.virtualUsdc - START_VU, "realUsdc tracks virtualUsdc");
    }

    // ------------------------------------------------------------ buy

    function test_Buy_HappyPath() public {
        uint256 amt = 1_000e6;
        (uint256 qOut, uint256 qFee, uint256 qUsed) = launchpad.quoteBuy(token, amt);
        assertEq(qUsed, amt);
        assertEq(qFee, 10e6);

        uint256 aliceUsdc = usdc.balanceOf(alice);
        uint256 spotBefore = launchpad.spotPrice(token);
        vm.prank(alice);
        uint256 out = launchpad.buy(token, amt, qOut);

        assertEq(out, qOut);
        assertEq(MemeToken(token).balanceOf(alice), qOut);
        assertEq(aliceUsdc - usdc.balanceOf(alice), amt);
        assertEq(launchpad.creatorFees(creator), qFee);
        ArcLaunchpad.Curve memory c = _curve(token);
        assertEq(c.realUsdc, amt - qFee);
        assertEq(c.virtualUsdc, START_VU + amt - qFee);
        assertEq(c.virtualTokens, 1_000_000_000e18 - qOut);
        assertGt(launchpad.spotPrice(token), spotBefore, "price rises on buy");
        assertEq(launchpad.progressBps(token), (amt - qFee) * 10000 / TARGET);
        _conserved();
    }

    function test_Buy_EmitsTrade() public {
        uint256 amt = 1_000e6;
        (uint256 qOut, uint256 qFee,) = launchpad.quoteBuy(token, amt);
        vm.expectEmit(true, true, false, true, address(launchpad));
        emit ArcLaunchpad.Trade(token, alice, true, amt, qOut, qFee, START_VU + amt - qFee, 1_000_000_000e18 - qOut);
        _buy(alice, token, amt);
    }

    function test_Buy_RevertsZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(ArcLaunchpad.ZeroAmount.selector);
        launchpad.buy(token, 0, 0);
    }

    function test_Buy_RevertsSlippage() public {
        (uint256 qOut,,) = launchpad.quoteBuy(token, 1_000e6);
        vm.prank(alice);
        vm.expectRevert(ArcLaunchpad.Slippage.selector);
        launchpad.buy(token, 1_000e6, qOut + 1);
    }

    function test_Buy_SlippageTriggeredByFrontrun() public {
        (uint256 qOut,,) = launchpad.quoteBuy(token, 1_000e6);
        _buy(bob, token, 5_000e6); // price moves before alice
        vm.prank(alice);
        vm.expectRevert(ArcLaunchpad.Slippage.selector);
        launchpad.buy(token, 1_000e6, qOut);
    }

    function test_Buy_RevertsWithoutAllowance() public {
        address poor = makeAddr("poor");
        usdc.mint(poor, 100e6);
        vm.prank(poor);
        vm.expectRevert();
        launchpad.buy(token, 100e6, 0);
    }

    function test_Buy_SplitBuysCostMoreFeeButSameCurvePoint() public {
        _buy(alice, token, 500e6);
        _buy(alice, token, 500e6);
        ArcLaunchpad.Curve memory c = _curve(token);
        assertEq(c.virtualUsdc, START_VU + 990e6);
        _conserved();
    }

    // ------------------------------------------------------------ sell

    function test_Sell_RoundTripLosesOnlyFeesAndRounding() public {
        uint256 amt = 2_000e6;
        uint256 before = usdc.balanceOf(alice);
        uint256 got = _buy(alice, token, amt);
        uint256 back = _sell(alice, token, got);
        uint256 loss = before - usdc.balanceOf(alice);

        assertEq(MemeToken(token).balanceOf(alice), 0);
        assertEq(MemeToken(token).balanceOf(address(launchpad)), 1_000_000_000e18);
        assertLt(back, amt, "never profitable");
        // buy fee 1% of amt + sell fee 1% of the gross (~net) => about 1.99%
        assertApproxEqAbs(loss, amt * 199 / 10000, 2e6 / 100);
        // creator got both fees
        assertEq(launchpad.creatorFees(creator), loss);
        ArcLaunchpad.Curve memory c = _curve(token);
        assertEq(c.virtualUsdc, START_VU, "back to start virtual USDC");
        assertEq(c.virtualTokens, 1_000_000_000e18);
        assertEq(c.realUsdc, 0);
        _conserved();
    }

    function test_Sell_HappyPathMatchesQuoteAndEmits() public {
        uint256 got = _buy(alice, token, 3_000e6);
        uint256 half = got / 2;
        (uint256 qOut, uint256 qFee) = launchpad.quoteSell(token, half);
        uint256 feesBefore = launchpad.creatorFees(creator);
        uint256 bal = usdc.balanceOf(alice);
        ArcLaunchpad.Curve memory c0 = _curve(token);

        vm.startPrank(alice);
        MemeToken(token).approve(address(launchpad), half);
        vm.expectEmit(true, true, false, false, address(launchpad));
        emit ArcLaunchpad.Trade(token, alice, false, qOut, half, qFee, 0, 0);
        uint256 out = launchpad.sell(token, half, qOut);
        vm.stopPrank();

        assertEq(out, qOut);
        assertEq(usdc.balanceOf(alice) - bal, qOut);
        assertEq(launchpad.creatorFees(creator) - feesBefore, qFee);
        assertEq(qFee, (qOut + qFee) / 100);
        ArcLaunchpad.Curve memory c1 = _curve(token);
        assertEq(c1.virtualTokens, c0.virtualTokens + half);
        assertEq(c1.realUsdc, c0.realUsdc - (qOut + qFee));
        assertEq(MemeToken(token).balanceOf(address(launchpad)), 1_000_000_000e18 - (got - half));
        _conserved();
    }

    function test_Sell_RevertsSlippage() public {
        uint256 got = _buy(alice, token, 1_000e6);
        (uint256 qOut,) = launchpad.quoteSell(token, got);
        vm.startPrank(alice);
        MemeToken(token).approve(address(launchpad), got);
        vm.expectRevert(ArcLaunchpad.Slippage.selector);
        launchpad.sell(token, got, qOut + 1);
        vm.stopPrank();
    }

    function test_Sell_RevertsZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(ArcLaunchpad.ZeroAmount.selector);
        launchpad.sell(token, 0, 0);
    }

    function test_Sell_RevertsMoreThanSoldOnCurve() public {
        uint256 got = _buy(alice, token, 1_000e6);
        vm.prank(bob);
        vm.expectRevert(ArcLaunchpad.InsufficientReserves.selector);
        launchpad.sell(token, got + 1, 0);
    }

    function test_Sell_RevertsWithoutBalanceOrAllowance() public {
        _buy(alice, token, 1_000e6);
        // bob holds no tokens (curve has sold some, so the reserve check passes)
        vm.startPrank(bob);
        MemeToken(token).approve(address(launchpad), type(uint256).max);
        vm.expectRevert();
        launchpad.sell(token, 1e18, 0);
        vm.stopPrank();
        // alice has tokens but no approval
        vm.prank(alice);
        vm.expectRevert();
        launchpad.sell(token, 1e18, 0);
    }

    function test_Sell_DustAmountRevertsZero() public {
        _buy(alice, token, 1_000e6);
        vm.startPrank(alice);
        MemeToken(token).approve(address(launchpad), 1);
        vm.expectRevert(ArcLaunchpad.ZeroAmount.selector);
        launchpad.sell(token, 1, 0);
        vm.stopPrank();
    }

    // ------------------------------------------------------------ creator fees

    function test_ClaimCreatorFees_PaysCreatorAndZeroes() public {
        _buy(alice, token, 1_000e6);
        uint256 got = _buy(bob, token, 1_000e6);
        _sell(bob, token, got / 2);
        uint256 owed = launchpad.creatorFees(creator);
        assertGt(owed, 20e6);

        uint256 before = usdc.balanceOf(creator);
        vm.expectEmit(true, false, false, true, address(launchpad));
        emit ArcLaunchpad.CreatorFeesClaimed(creator, owed);
        vm.prank(creator);
        launchpad.claimCreatorFees();

        assertEq(usdc.balanceOf(creator) - before, owed);
        assertEq(launchpad.creatorFees(creator), 0);
        _conserved();

        vm.prank(creator);
        vm.expectRevert(ArcLaunchpad.NoFees.selector);
        launchpad.claimCreatorFees();
    }

    function test_ClaimCreatorFees_RevertsForNonCreator() public {
        _buy(alice, token, 1_000e6);
        vm.prank(alice); // trader is not entitled to fees
        vm.expectRevert(ArcLaunchpad.NoFees.selector);
        launchpad.claimCreatorFees();
        assertEq(launchpad.creatorFees(creator), 10e6, "creator entitlement untouched");
    }

    function test_CreatorFees_AreSeparatedPerCreator() public {
        address token2 = _create(alice, 0);
        _buy(bob, token, 1_000e6);
        _buy(bob, token2, 2_000e6);
        assertEq(launchpad.creatorFees(creator), 10e6);
        assertEq(launchpad.creatorFees(alice), 20e6);
        // creator can't drain more than owed
        vm.prank(creator);
        launchpad.claimCreatorFees();
        assertEq(usdc.balanceOf(address(launchpad)), (1_000e6 - 10e6) + (2_000e6 - 20e6) + 20e6);
    }

    function test_CreatorFees_FromInitialBuyBelongToCreator() public {
        vm.prank(creator);
        address t = launchpad.createToken("A", "A", "", 1_000e6, 0);
        assertEq(launchpad.creatorFees(creator), 10e6);
        assertEq(_curve(t).realUsdc, 990e6);
    }

    // ------------------------------------------------------------ views

    function test_Views_QuoteBuyMatchesBuyIncludingFee() public {
        (uint256 o, uint256 f, uint256 u) = launchpad.quoteBuy(token, 777_777);
        assertEq(u, 777_777);
        assertEq(f, 7_777);
        vm.prank(alice);
        assertEq(launchpad.buy(token, 777_777, 0), o);
    }

    function test_Views_ProgressAndSpotMonotonic() public {
        uint256 p0 = launchpad.spotPrice(token);
        assertEq(launchpad.progressBps(token), 0);
        _buy(alice, token, 10_000e6);
        assertGt(launchpad.spotPrice(token), p0);
        assertEq(launchpad.progressBps(token), (10_000e6 - 100e6) * 10000 / TARGET);
    }

    // ------------------------------------------------------------ fuzz

    function testFuzz_BuySellNeverProfitable(uint256 amt, uint256 fracBps) public {
        amt = bound(amt, 1e4, 30_000e6);
        fracBps = bound(fracBps, 1, 10000);
        uint256 before = usdc.balanceOf(alice);
        uint256 got = _buy(alice, token, amt);
        uint256 sellAmt = got * fracBps / 10000;
        if (sellAmt == 0) return;
        vm.startPrank(alice);
        MemeToken(token).approve(address(launchpad), sellAmt);
        try launchpad.sell(token, sellAmt, 0) {} catch {
            vm.stopPrank();
            return; // dust sale that rounds to zero is allowed to revert
        }
        vm.stopPrank();
        // value held after: cash + tokens valued at nothing => cash can't exceed starting cash
        assertLe(usdc.balanceOf(alice), before);
        _conserved();
    }

    function testFuzz_BuyConservation(uint256 a, uint256 b) public {
        a = bound(a, 1e3, 20_000e6);
        b = bound(b, 1e3, 20_000e6);
        _buy(alice, token, a);
        _buy(bob, token, b);
        ArcLaunchpad.Curve memory c = _curve(token);
        if (!c.graduated) {
            assertGe(c.virtualUsdc * c.virtualTokens, START_VU * 1_000_000_000e18, "k never decreases");
            _conserved();
        }
    }
}
