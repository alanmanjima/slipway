// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2RouterBase} from "./ArcV2.RouterBase.t.sol";
import {MockDec} from "./ArcV2.Base.t.sol";
import {ArcRouterV2} from "../ArcRouterV2.sol";
import {ArcStableFactory} from "../ArcStableFactory.sol";

contract ArcV2RouterRevertTest is ArcV2RouterBase {
    // ------------------------------------------------------------ deadline / slippage

    function test_Swap_RevertsAfterDeadline() public {
        (address[] memory p, address[] memory path) = _r2();
        vm.warp(deadline + 1);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.Expired.selector);
        r.swapExactIn(p, path, 1_000e6, 0, bob, deadline);
    }

    function test_Swap_SucceedsExactlyAtDeadline() public {
        (address[] memory p, address[] memory path) = _r2();
        vm.warp(deadline);
        _swapAs(alice, p, path, 1_000e6, 0, bob);
    }

    function test_Swap_RevertsWhenBelowMinAmountOut() public {
        (address[] memory p, address[] memory path) = _r3();
        uint256 q = r.getAmountsOut(p, path, 1_000e6)[3];
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.swapExactIn(p, path, 1_000e6, q + 1, bob, deadline);
    }

    function test_Swap_RevertsWhenPriceMovesBeforeExecution() public {
        (address[] memory p, address[] memory path) = _r1Stable();
        uint256 q = r.getAmountsOut(p, path, 1_000e6)[1];
        // front-run: bob pushes the same direction
        _swapAs(bob, p, path, 200_000e6, 0, bob);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.swapExactIn(p, path, 1_000e6, q, alice, deadline);
    }

    function test_Swap_RevertsZeroAmount() public {
        (address[] memory p, address[] memory path) = _r1Stable();
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.swapExactIn(p, path, 0, 0, bob, deadline);
    }

    function test_Swap_RevertsWhenLastHopQuotesZero() public {
        (address[] memory p, address[] memory path) = _r2();
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.InsufficientLiquidity.selector);
        r.swapExactIn(p, path, 1, 0, bob, deadline);
    }

    function test_Swap_RevertsWithoutApproval() public {
        address carol = makeAddr("carol");
        a6.mint(carol, 10_000e6);
        (address[] memory p, address[] memory path) = _r1Stable();
        vm.prank(carol);
        vm.expectRevert();
        r.swapExactIn(p, path, 1_000e6, 0, carol, deadline);
    }

    function test_Swap_RevertsWithoutBalance() public {
        address carol = makeAddr("carol");
        vm.startPrank(carol);
        a6.approve(address(r), type(uint256).max);
        (address[] memory p, address[] memory path) = _r1Stable();
        vm.expectRevert();
        r.swapExactIn(p, path, 1_000e6, 0, carol, deadline);
        vm.stopPrank();
    }

    function test_Swap_ReentrantlessState_NothingMovedOnRevert() public {
        (address[] memory p, address[] memory path) = _r2();
        uint256 aBal = _bal(address(a6), alice);
        uint256 res = sAB.reserve0();
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.swapExactIn(p, path, 1_000e6, type(uint256).max, bob, deadline);
        assertEq(_bal(address(a6), alice), aBal);
        assertEq(sAB.reserve0(), res);
    }

    // ------------------------------------------------------------ pair validation

    function test_Route_RevertsInvalidPair() public {
        address[] memory path = _arr2(address(a6), address(b6));
        address[] memory bad = _arr1(makeAddr("randomPair"));
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountsOut(bad, path, 1e6);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.swapExactIn(bad, path, 1e6, 0, bob, deadline);
        // a token, the router, and zero are not pairs either
        bad[0] = address(a6);
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountsOut(bad, path, 1e6);
        bad[0] = address(0);
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountsOut(bad, path, 1e6);
    }

    function test_Route_RevertsPairFromUnregisteredFactory() public {
        ArcStableFactory rogue = new ArcStableFactory();
        address fake = rogue.createPair(address(a6), address(b6), 1);
        a6.mint(fake, 1_000e6);
        b6.mint(fake, 1_000e6);
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountsOut(_arr1(fake), _arr2(address(a6), address(b6)), 1e6);
    }

    function test_Route_RevertsInvalidPairInMiddleOfRoute() public {
        address[] memory p = _arr3(address(sAB), makeAddr("fake"), address(sCD));
        (, address[] memory path) = _r3();
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountsOut(p, path, 1e6);
    }

    function test_Route_RevertsRepeatedPair() public {
        address[] memory p = _arr2(address(sAB), address(sAB));
        address[] memory path = _arr3(address(a6), address(b6), address(a6));
        vm.expectRevert(ArcRouterV2.RepeatedPair.selector);
        r.getAmountsOut(p, path, 1e6);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.RepeatedPair.selector);
        r.swapExactIn(p, path, 1_000e6, 0, bob, deadline);
    }

    function test_Route_RevertsPairReusedAfterTokenMismatch() public {
        address[] memory p = _arr3(address(sAB), address(cBC), address(sAB));
        address[] memory path = _arr4(address(a6), address(b6), address(c6), address(b6));
        // third hop C->B uses sAB (A/B) so it is a token mismatch before the repeat is considered
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountsOut(p, path, 1e6);
    }

    function test_Route_RevertsRepeatedTokenAcrossDistinctPairs() public {
        // A -sAB-> B -cAB-> A : two different pools, same tokens: arbitrage-style loop is rejected
        address[] memory p = _arr2(address(sAB), address(cAB));
        address[] memory path = _arr3(address(a6), address(b6), address(a6));
        vm.expectRevert(ArcRouterV2.RepeatedToken.selector);
        r.getAmountsOut(p, path, 1e6);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.RepeatedToken.selector);
        r.swapExactIn(p, path, 1_000e6, 0, alice, deadline);
    }

    function test_Route_RevertsRepeatedTokenAtEnds() public {
        // A-B stable, B-C stable, then C-A pool, closing the loop
        address cA = address(_mkCp(address(c6), address(a6), 30));
        _seed(cA, address(c6), R6, address(a6), R6, lp);
        address[] memory p = _arr3(address(sAB), address(sBC), cA);
        address[] memory path = _arr4(address(a6), address(b6), address(c6), address(a6));
        vm.expectRevert(ArcRouterV2.RepeatedToken.selector);
        r.getAmountsOut(p, path, 1e6);
    }

    // ------------------------------------------------------------ path shape

    function test_Route_RevertsBrokenPath() public {
        (address[] memory p,) = _r2();
        // second hop's input (B) is correct but output D is not in cBC
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountsOut(p, _arr3(address(a6), address(b6), address(d18)), 1e6);
        // first hop input token not in sAB
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountsOut(p, _arr3(address(c6), address(b6), address(c6)), 1e6);
        // discontinuity: path[1] = A instead of B
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountsOut(p, _arr3(address(a6), address(a6), address(c6)), 1e6);
    }

    function test_Route_RevertsTokenInWrongPair() public {
        // cBC is B/C, but the path says A->B
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountsOut(_arr1(address(cBC)), _arr2(address(a6), address(b6)), 1e6);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.swapExactIn(_arr1(address(sCD)), _arr2(address(a6), address(b6)), 1e6, 0, bob, deadline);
        // same token on both ends of a hop
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountsOut(_arr1(address(sAB)), _arr2(address(a6), address(a6)), 1e6);
    }

    function test_Route_RevertsBadLengths() public {
        address[] memory none = new address[](0);
        vm.expectRevert(ArcRouterV2.InvalidPath.selector);
        r.getAmountsOut(none, none, 1e6);
        // pairs/path length mismatch
        vm.expectRevert(ArcRouterV2.InvalidPath.selector);
        r.getAmountsOut(_arr1(address(sAB)), _arr3(address(a6), address(b6), address(c6)), 1e6);
        vm.expectRevert(ArcRouterV2.InvalidPath.selector);
        r.getAmountsOut(_arr2(address(sAB), address(cBC)), _arr2(address(a6), address(b6)), 1e6);
        // more than four pools
        address[] memory five = new address[](5);
        address[] memory six = new address[](6);
        for (uint256 i; i < 5; ++i) five[i] = address(sAB);
        for (uint256 i; i < 6; ++i) six[i] = i % 2 == 0 ? address(a6) : address(b6);
        vm.expectRevert(ArcRouterV2.InvalidPath.selector);
        r.getAmountsOut(five, six, 1e6);
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.InvalidPath.selector);
        r.swapExactIn(five, six, 1e6, 0, bob, deadline);
    }

    // ------------------------------------------------------------ recipient

    function test_Swap_RejectsRecipientThatIsAnyPair() public {
        (address[] memory p, address[] memory path) = _r2();
        address[5] memory pools = [address(sAB), address(cAB), address(sBC), address(cBC), address(sCD)];
        for (uint256 i; i < pools.length; ++i) {
            vm.prank(alice);
            vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
            r.swapExactIn(p, path, 1_000e6, 0, pools[i], deadline);
        }
    }

    function test_Swap_RejectsRecipientRouterZeroOrPathToken() public {
        (address[] memory p, address[] memory path) = _r2();
        address[5] memory bad = [address(r), address(0), address(a6), address(b6), address(c6)];
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(alice);
            vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
            r.swapExactIn(p, path, 1_000e6, 0, bad[i], deadline);
        }
    }

    function test_Swap_RecipientRejectedEvenForSingleHopInPool() public {
        (address[] memory p, address[] memory path) = _r1Stable();
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
        r.swapExactIn(p, path, 1_000e6, 0, address(sAB), deadline);
        // nothing moved
        _assertAllSynced();
    }

    function test_Swap_RejectsRecipientToken_NotInPath() public {
        // D is not in the A->B route so it is a harmless address for the recipient check
        (address[] memory p, address[] memory path) = _r1Stable();
        _swapAs(alice, p, path, 1_000e6, 0, address(d18));
        assertGt(_bal(address(b6), address(d18)), 0);
    }
}
