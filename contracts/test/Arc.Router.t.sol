// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcTestBase, MockERC20} from "./Arc.Base.t.sol";
import {ArcPair} from "../ArcPair.sol";
import {ArcRouter} from "../ArcRouter.sol";

contract ArcRouterTest is ArcTestBase {
    ArcPair internal pair;
    MockERC20 internal t0;
    MockERC20 internal t1;
    address internal sink = makeAddr("sink");
    uint256 internal deadline;

    function setUp() public override {
        super.setUp();
        pair = _newPair(30);
        t0 = MockERC20(pair.token0());
        t1 = MockERC20(pair.token1());
        deadline = block.timestamp + 1 hours;
    }

    function _addInitial(uint256 a0, uint256 a1) internal returns (uint256 lp) {
        vm.prank(alice);
        (,, lp) = router.addLiquidity(address(pair), a0, a1, 0, 0, alice, deadline);
    }

    // ------------------------------------------------------------ constructor

    function test_Constructor() public {
        assertEq(address(router.factory()), address(factory));
        vm.expectRevert(ArcRouter.InvalidFactory.selector);
        new ArcRouter(address(0));
        vm.expectRevert(ArcRouter.InvalidFactory.selector);
        new ArcRouter(alice);
    }

    // ------------------------------------------------------------ addLiquidity

    function test_AddLiquidity_FirstDepositTakesDesired() public {
        uint256 b0 = t0.balanceOf(alice);
        uint256 b1 = t1.balanceOf(alice);
        vm.prank(alice);
        (uint256 a0, uint256 a1, uint256 lp) = router.addLiquidity(address(pair), 2_000e6, 500e6, 0, 0, bob, deadline);
        assertEq(a0, 2_000e6);
        assertEq(a1, 500e6);
        assertEq(lp, 1_000e6 - 1000);
        assertEq(pair.balanceOf(bob), lp);
        assertEq(b0 - t0.balanceOf(alice), 2_000e6);
        assertEq(b1 - t1.balanceOf(alice), 500e6);
        // router is noncustodial
        assertEq(t0.balanceOf(address(router)), 0);
        assertEq(t1.balanceOf(address(router)), 0);
    }

    function test_AddLiquidity_SecondDepositUsesOptimalAmounts() public {
        _addInitial(1_000e6, 2_000e6);
        uint256 b0 = t0.balanceOf(bob);
        uint256 b1 = t1.balanceOf(bob);
        // token1 is limiting: desired (500, 400) on a 1:2 pool -> (200, 400)
        vm.prank(bob);
        (uint256 a0, uint256 a1,) = router.addLiquidity(address(pair), 500e6, 400e6, 0, 0, bob, deadline);
        assertEq(a0, 200e6);
        assertEq(a1, 400e6);
        assertEq(b0 - t0.balanceOf(bob), 200e6);
        assertEq(b1 - t1.balanceOf(bob), 400e6);
        // token0 is limiting: desired (100, 900) -> (100, 200)
        vm.prank(bob);
        (a0, a1,) = router.addLiquidity(address(pair), 100e6, 900e6, 0, 0, bob, deadline);
        assertEq(a0, 100e6);
        assertEq(a1, 200e6);
    }

    function test_QuoteAddLiquidity() public {
        (uint256 a0, uint256 a1) = router.quoteAddLiquidity(address(pair), 7, 9);
        assertEq(a0, 7);
        assertEq(a1, 9);
        _addInitial(1_000e6, 2_000e6);
        (a0, a1) = router.quoteAddLiquidity(address(pair), 100e6, 1_000e6);
        assertEq(a0, 100e6);
        assertEq(a1, 200e6);
        vm.expectRevert(ArcRouter.ZeroAmount.selector);
        router.quoteAddLiquidity(address(pair), 0, 1);
        vm.expectRevert(ArcRouter.ZeroAmount.selector);
        router.quoteAddLiquidity(address(pair), 1, 0);
        vm.expectRevert(ArcRouter.InvalidPair.selector);
        router.quoteAddLiquidity(alice, 1, 1);
    }

    function test_AddLiquidity_SlippageMinimums() public {
        _addInitial(1_000e6, 2_000e6);
        vm.startPrank(bob);
        // optimal is (200, 400)
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.addLiquidity(address(pair), 500e6, 400e6, 200e6 + 1, 0, bob, deadline);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.addLiquidity(address(pair), 500e6, 400e6, 0, 400e6 + 1, bob, deadline);
        router.addLiquidity(address(pair), 500e6, 400e6, 200e6, 400e6, bob, deadline); // exact mins pass
        vm.stopPrank();
    }

    function test_AddLiquidity_RevertsExpiredAndBadArgs() public {
        vm.startPrank(alice);
        vm.expectRevert(ArcRouter.Expired.selector);
        router.addLiquidity(address(pair), 1e6, 1e6, 0, 0, alice, block.timestamp - 1);
        vm.expectRevert(ArcRouter.InvalidPair.selector);
        router.addLiquidity(address(0xBEEF), 1e6, 1e6, 0, 0, alice, deadline);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.addLiquidity(address(pair), 1e6, 1e6, 0, 0, address(0), deadline);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.addLiquidity(address(pair), 1e6, 1e6, 0, 0, address(pair), deadline);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.addLiquidity(address(pair), 1e6, 1e6, 0, 0, address(router), deadline);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.addLiquidity(address(pair), 1e6, 1e6, 0, 0, address(t0), deadline);
        vm.expectRevert(ArcRouter.ZeroAmount.selector);
        router.addLiquidity(address(pair), 0, 1e6, 0, 0, alice, deadline);
        vm.stopPrank();
    }

    function test_AddLiquidity_ZeroSidedOptimalAmountRevertsSlippage() public {
        _addInitial(1_000_000e6, 1_000e6); // 1000:1 pool
        vm.prank(bob);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.addLiquidity(address(pair), 1, 500, 0, 0, bob, deadline); // optimal token1 for 1 wei token0 rounds to 0
    }

    function test_AddLiquidity_AllowsDeadlineEqualToNow() public {
        vm.prank(alice);
        router.addLiquidity(address(pair), 1e6, 1e6, 0, 0, alice, block.timestamp);
    }

    // ------------------------------------------------------------ removeLiquidity

    function test_RemoveLiquidity_Happy() public {
        uint256 lp = _addInitial(1_000e6, 4_000e6);
        uint256 supply = pair.totalSupply();
        uint256 e0 = lp * 1_000e6 / supply;
        uint256 e1 = lp * 4_000e6 / supply;
        vm.startPrank(alice);
        pair.approve(address(router), lp);
        (uint256 a0, uint256 a1) = router.removeLiquidity(address(pair), lp, e0, e1, sink, deadline);
        vm.stopPrank();
        assertEq(a0, e0);
        assertEq(a1, e1);
        assertEq(t0.balanceOf(sink), e0);
        assertEq(t1.balanceOf(sink), e1);
        assertEq(pair.balanceOf(alice), 0);
        assertEq(pair.balanceOf(address(router)), 0);
    }

    function test_RemoveLiquidity_SlippageAndGuards() public {
        uint256 lp = _addInitial(1_000e6, 4_000e6);
        uint256 supply = pair.totalSupply();
        uint256 e0 = lp * 1_000e6 / supply;
        uint256 e1 = lp * 4_000e6 / supply;
        vm.startPrank(alice);
        pair.approve(address(router), lp);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.removeLiquidity(address(pair), lp, e0 + 1, 0, sink, deadline);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.removeLiquidity(address(pair), lp, 0, e1 + 1, sink, deadline);
        vm.expectRevert(ArcRouter.ZeroAmount.selector);
        router.removeLiquidity(address(pair), 0, 0, 0, sink, deadline);
        vm.expectRevert(ArcRouter.Expired.selector);
        router.removeLiquidity(address(pair), lp, 0, 0, sink, block.timestamp - 1);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.removeLiquidity(address(pair), lp, 0, 0, address(pair), deadline);
        vm.expectRevert(ArcRouter.InvalidPair.selector);
        router.removeLiquidity(address(0xBEEF), lp, 0, 0, sink, deadline);
        vm.stopPrank();
        assertEq(pair.balanceOf(alice), lp, "failed attempts moved nothing");
    }

    function test_RemoveLiquidity_RevertsWithoutLpApproval() public {
        uint256 lp = _addInitial(1_000e6, 1_000e6);
        vm.prank(alice);
        vm.expectRevert();
        router.removeLiquidity(address(pair), lp, 0, 0, sink, deadline);
    }

    // ------------------------------------------------------------ swapExactIn / getAmountOut

    function test_GetAmountOut_MatchesFormulaBothDirections() public {
        _addInitial(1_000e6, 2_000e6);
        uint256 amtIn = 10e6;
        uint256 expect0 = (amtIn * 9970 * 2_000e6) / (1_000e6 * 10000 + amtIn * 9970);
        assertEq(router.getAmountOut(address(pair), address(t0), amtIn), expect0);
        uint256 expect1 = (amtIn * 9970 * 1_000e6) / (2_000e6 * 10000 + amtIn * 9970);
        assertEq(router.getAmountOut(address(pair), address(t1), amtIn), expect1);
    }

    function test_GetAmountOut_Reverts() public {
        vm.expectRevert(ArcRouter.InsufficientLiquidity.selector);
        router.getAmountOut(address(pair), address(t0), 1);
        _addInitial(1_000e6, 1_000e6);
        vm.expectRevert(ArcRouter.ZeroAmount.selector);
        router.getAmountOut(address(pair), address(t0), 0);
        vm.expectRevert(ArcRouter.InvalidToken.selector);
        router.getAmountOut(address(pair), address(0xCAFE), 1);
        vm.expectRevert(ArcRouter.InvalidPair.selector);
        router.getAmountOut(address(0xCAFE), address(t0), 1);
    }

    function test_SwapExactIn_Happy() public {
        _addInitial(1_000e6, 2_000e6);
        uint256 quote = router.getAmountOut(address(pair), address(t0), 10e6);
        uint256 b0 = t0.balanceOf(bob);
        vm.prank(bob);
        uint256 out = router.swapExactIn(address(pair), address(t0), 10e6, quote, sink, deadline);
        assertEq(out, quote);
        assertEq(t1.balanceOf(sink), quote);
        assertEq(b0 - t0.balanceOf(bob), 10e6);
        assertEq(t0.balanceOf(address(router)) + t1.balanceOf(address(router)), 0);
        // other direction
        quote = router.getAmountOut(address(pair), address(t1), 10e6);
        vm.prank(bob);
        out = router.swapExactIn(address(pair), address(t1), 10e6, quote, sink, deadline);
        assertEq(t0.balanceOf(sink), out);
    }

    function test_SwapExactIn_SlippageRevert() public {
        _addInitial(1_000e6, 2_000e6);
        uint256 quote = router.getAmountOut(address(pair), address(t0), 10e6);
        vm.prank(bob);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.swapExactIn(address(pair), address(t0), 10e6, quote + 1, sink, deadline);
    }

    function test_SwapExactIn_SlippageWhenPriceMovedByFrontrun() public {
        _addInitial(1_000e6, 1_000e6);
        uint256 quote = router.getAmountOut(address(pair), address(t0), 10e6);
        vm.prank(attacker);
        router.swapExactIn(address(pair), address(t0), 200e6, 0, attacker, deadline);
        vm.prank(bob);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.swapExactIn(address(pair), address(t0), 10e6, quote, sink, deadline);
    }

    function test_SwapExactIn_DustOutputRevertsSlippage() public {
        _addInitial(1_000e6, 1_000e6);
        // 1 wei in -> 0 out
        vm.prank(bob);
        vm.expectRevert(ArcRouter.Slippage.selector);
        router.swapExactIn(address(pair), address(t0), 1, 0, sink, deadline);
    }

    function test_SwapExactIn_DeadlineAndGuards() public {
        _addInitial(1_000e6, 1_000e6);
        vm.startPrank(bob);
        vm.expectRevert(ArcRouter.Expired.selector);
        router.swapExactIn(address(pair), address(t0), 1e6, 0, sink, block.timestamp - 1);
        vm.warp(deadline + 1);
        vm.expectRevert(ArcRouter.Expired.selector);
        router.swapExactIn(address(pair), address(t0), 1e6, 0, sink, deadline);
        vm.warp(deadline);
        router.swapExactIn(address(pair), address(t0), 1e6, 0, sink, deadline); // == deadline ok
        vm.expectRevert(ArcRouter.InvalidPair.selector);
        router.swapExactIn(address(0xBEEF), address(t0), 1e6, 0, sink, deadline);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.swapExactIn(address(pair), address(t0), 1e6, 0, address(pair), deadline);
        vm.expectRevert(ArcRouter.InvalidRecipient.selector);
        router.swapExactIn(address(pair), address(t0), 1e6, 0, address(t1), deadline);
        vm.expectRevert(ArcRouter.InvalidToken.selector);
        router.swapExactIn(address(pair), address(0xCAFE), 1e6, 0, sink, deadline);
        vm.expectRevert(ArcRouter.ZeroAmount.selector);
        router.swapExactIn(address(pair), address(t0), 0, 0, sink, deadline);
        vm.stopPrank();
    }

    function test_SwapExactIn_RejectsPairNotFromFactory() public {
        ArcPair rogue = new ArcPair(address(usdc) < address(stable) ? address(usdc) : address(stable),
            address(usdc) < address(stable) ? address(stable) : address(usdc), 30);
        vm.prank(bob);
        vm.expectRevert(ArcRouter.InvalidPair.selector);
        router.swapExactIn(address(rogue), address(usdc), 1e6, 0, sink, deadline);
    }

    // ------------------------------------------------------------ fuzz

    function _fundBig() internal {
        usdc.mint(alice, 1e27);
        stable.mint(alice, 1e27);
        usdc.mint(bob, 1e27);
        stable.mint(bob, 1e27);
    }

    function testFuzz_SwapExactInAcrossFeeTiers(uint256 tier, uint256 r0, uint256 r1, uint256 amtIn, bool zeroForOne) public {
        _fundBig();
        uint256[3] memory fees = [uint256(5), 30, 100];
        ArcPair p = fees[tier % 3] == 30 ? pair : _newPair(fees[tier % 3]);
        r0 = bound(r0, 1e6, 1e24);
        r1 = bound(r1, 1e6, 1e24);
        vm.prank(alice);
        router.addLiquidity(address(p), r0, r1, 0, 0, alice, deadline);
        address tin = zeroForOne ? p.token0() : p.token1();
        address tout = zeroForOne ? p.token1() : p.token0();
        amtIn = bound(amtIn, 1e3, (zeroForOne ? r0 : r1) * 5);
        uint256 quote = router.getAmountOut(address(p), tin, amtIn);
        vm.assume(quote > 0);
        uint256 kBefore = uint256(p.reserve0()) * p.reserve1();
        vm.prank(bob);
        uint256 out = router.swapExactIn(address(p), tin, amtIn, quote, sink, deadline);
        assertEq(out, quote);
        assertEq(MockERC20(tout).balanceOf(sink), quote);
        assertGe(uint256(p.reserve0()) * p.reserve1(), kBefore);
    }

    function testFuzz_AddThenRemoveReturnsAtMostDeposit(uint256 r0, uint256 r1, uint256 d0, uint256 d1) public {
        _fundBig();
        r0 = bound(r0, 1e6, 1e24);
        r1 = bound(r1, 1e6, 1e24);
        _addInitial(r0, r1);
        d0 = bound(d0, 1e6, 1e24);
        d1 = bound(d1, 1e6, 1e24);
        (uint256 q0, uint256 q1) = router.quoteAddLiquidity(address(pair), d0, d1);
        vm.assume(q0 > 0 && q1 > 0); // zero-sided deposits are rejected with Slippage by design
        vm.startPrank(bob);
        uint256 a0;
        uint256 a1;
        uint256 lp;
        try router.addLiquidity(address(pair), d0, d1, 0, 0, bob, deadline) returns (uint256 x, uint256 y, uint256 z) {
            (a0, a1, lp) = (x, y, z);
        } catch {
            vm.stopPrank();
            return; // dust deposit minting zero LP reverts (InsufficientLiquidity) by design
        }
        pair.approve(address(router), lp);
        try router.removeLiquidity(address(pair), lp, 0, 0, bob, deadline) returns (uint256 o0, uint256 o1) {
            assertLe(o0, a0);
            assertLe(o1, a1);
        } catch {} // a side rounding to zero reverts InsufficientLiquidity by design
        vm.stopPrank();
        assertLe(a0, d0);
        assertLe(a1, d1);
    }
}
