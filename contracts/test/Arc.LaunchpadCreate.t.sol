// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcTestBase, MockERC20} from "./Arc.Base.t.sol";
import {ArcPair} from "../ArcPair.sol";
import {ArcFactory} from "../ArcFactory.sol";
import {MemeToken} from "../MemeToken.sol";
import {ArcLaunchpad} from "../ArcLaunchpad.sol";

contract ArcLaunchpadCreateTest is ArcTestBase {
    // ------------------------------------------------------------ constructor

    function test_Constructor_StoresConfig() public view {
        assertEq(address(launchpad.usdc()), address(usdc));
        assertEq(address(launchpad.factory()), address(factory));
        assertEq(launchpad.graduationTargetUsdc(), TARGET);
        assertEq(launchpad.tokensLength(), 0);
    }

    function test_Constructor_RevertsOnBadConfig() public {
        address f = address(factory);
        address u = address(usdc);
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(address(0), f, TARGET);
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(u, address(0), TARGET);
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(u, u, TARGET);
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(alice, f, TARGET); // usdc has no code
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(u, alice, TARGET); // factory has no code
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(u, f, 0);
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(u, f, TARGET + 1); // not divisible by 4
        vm.expectRevert(ArcLaunchpad.InvalidConfiguration.selector);
        new ArcLaunchpad(u, f, ((uint256(type(uint112).max) / 5) + 1) * 4); // overflows pool reserve budget
    }

    // ------------------------------------------------------------ createToken end to end

    function test_CreateToken_EndToEnd() public {
        address predicted = vm.computeCreateAddress(address(launchpad), 1);
        address predictedPair = vm.computeCreateAddress(address(factory), 1);

        vm.expectEmit(true, true, false, true, address(launchpad));
        emit ArcLaunchpad.TokenCreated(predicted, creator, "Meme", "MEME", predictedPair);
        address token = _create(creator, 0);

        assertEq(token, predicted, "token at predicted CREATE address");
        assertGt(token.code.length, 0);
        address pair = factory.getPair(token, address(usdc), 30);
        assertEq(pair, predictedPair);
        assertTrue(factory.isPair(pair));

        MemeToken m = MemeToken(token);
        assertEq(m.name(), "Meme");
        assertEq(m.symbol(), "MEME");
        assertEq(m.launchpad(), address(launchpad));
        assertEq(m.lockedPair(), pair);
        assertFalse(m.graduated());
        assertEq(m.totalSupply(), 1_000_000_000e18);
        assertEq(m.balanceOf(address(launchpad)), 1_000_000_000e18);

        ArcLaunchpad.Curve memory c = _curve(token);
        assertEq(c.creator, creator);
        assertEq(c.virtualUsdc, START_VU);
        assertEq(c.virtualTokens, 1_000_000_000e18);
        assertEq(c.realUsdc, 0);
        assertFalse(c.graduated);
        assertEq(c.pair, pair);
        assertEq(c.createdAt, block.timestamp);
        assertEq(c.description, "a meme");
        assertEq(launchpad.tokensLength(), 1);
        assertEq(launchpad.tokenAt(0), token);
        assertEq(launchpad.progressBps(token), 0);
        // pair is a 30 bps pool with USDC + token
        assertEq(ArcPair(pair).feeBps(), 30);
    }

    function test_CreateToken_WithInitialBuy() public {
        uint256 amt = 1_000e6;
        uint256 balBefore = usdc.balanceOf(creator);
        (uint256 q,,) = _previewBuyAfterCreate(amt);
        vm.prank(creator);
        address token = launchpad.createToken("Meme", "MEME", "", amt, q);
        assertEq(MemeToken(token).balanceOf(creator), q);
        assertEq(balBefore - usdc.balanceOf(creator), amt);
        assertEq(launchpad.creatorFees(creator), amt / 100);
        assertEq(_curve(token).realUsdc, amt - amt / 100);
    }

    /// @dev Replicates curve math: tokensOut = VT0 - ceil(VU0*VT0/(VU0+net))
    function _previewBuyAfterCreate(uint256 amt) internal pure returns (uint256 q, uint256 fee, uint256 net) {
        fee = amt / 100;
        net = amt - fee;
        uint256 k = START_VU * 1_000_000_000e18;
        uint256 newVu = START_VU + net;
        uint256 newVt = (k + newVu - 1) / newVu;
        q = 1_000_000_000e18 - newVt;
    }

    function test_CreateToken_RevertsSlippageOnInitialBuy() public {
        (uint256 q,,) = _previewBuyAfterCreate(1_000e6);
        vm.prank(creator);
        vm.expectRevert(ArcLaunchpad.Slippage.selector);
        launchpad.createToken("Meme", "MEME", "", 1_000e6, q + 1);
        assertEq(launchpad.tokensLength(), 0, "failed creation fully reverted");
    }

    function test_CreateToken_RevertsMinTokensWithoutInitialBuy() public {
        vm.prank(creator);
        vm.expectRevert(ArcLaunchpad.Slippage.selector);
        launchpad.createToken("Meme", "MEME", "", 0, 1);
    }

    function test_CreateToken_RevertsInvalidMetadata() public {
        vm.startPrank(creator);
        vm.expectRevert(ArcLaunchpad.InvalidMetadata.selector);
        launchpad.createToken("", "MEME", "", 0, 0);
        vm.expectRevert(ArcLaunchpad.InvalidMetadata.selector);
        launchpad.createToken("012345678901234567890123456789012", "MEME", "", 0, 0); // 33
        vm.expectRevert(ArcLaunchpad.InvalidMetadata.selector);
        launchpad.createToken("Meme", "", "", 0, 0);
        vm.expectRevert(ArcLaunchpad.InvalidMetadata.selector);
        launchpad.createToken("Meme", "01234567890", "", 0, 0); // 11
        vm.expectRevert(ArcLaunchpad.InvalidMetadata.selector);
        launchpad.createToken("Meme", "MEME", string(new bytes(281)), 0, 0);
        vm.stopPrank();
    }

    function test_CreateToken_AcceptsMaxLengthMetadata() public {
        vm.prank(creator);
        address t = launchpad.createToken(
            "01234567890123456789012345678901", "0123456789", string(new bytes(280)), 0, 0
        );
        assertEq(bytes(_curve(t).description).length, 280);
    }

    function test_CreateToken_RevertsWhenInitialBuyNotApproved() public {
        vm.prank(makeAddr("noapproval"));
        vm.expectRevert();
        launchpad.createToken("Meme", "MEME", "", 1e6, 0);
    }

    // ------------------------------------------------------------ repeated creation / nonce encoding

    function test_CreateToken_SeveralTokensDistinct() public {
        for (uint256 i; i < 5; ++i) {
            address predicted = vm.computeCreateAddress(address(launchpad), 1 + i);
            address who = i % 2 == 0 ? creator : alice;
            address t = _create(who, i * 10e6);
            assertEq(t, predicted);
            assertEq(launchpad.tokenAt(i), t);
            assertEq(_curve(t).creator, who);
            assertEq(factory.getPair(t, address(usdc), 30), _curve(t).pair);
        }
        assertEq(launchpad.tokensLength(), 5);
        assertEq(factory.allPairsLength(), 5);
    }

    /// @dev Crosses the RLP nonce encoding boundaries: <128 (1 byte), 128..255 (0x81), >=256 (0x82).
    function test_CreateToken_NoncePast127And255() public {
        for (uint256 i; i < 300; ++i) {
            address predicted = vm.computeCreateAddress(address(launchpad), 1 + i);
            vm.prank(creator);
            address t = launchpad.createToken("M", "M", "", 0, 0);
            assertEq(t, predicted);
        }
        assertEq(launchpad.tokensLength(), 300);
        // still functional at high nonce
        address last = launchpad.tokenAt(299);
        _buy(alice, last, 100e6);
        assertGt(MemeToken(last).balanceOf(alice), 0);
    }

    function test_CreateToken_UnknownTokenQueriesRevert() public {
        vm.expectRevert(ArcLaunchpad.UnknownToken.selector);
        launchpad.getCurve(address(0x1234));
        vm.expectRevert(ArcLaunchpad.UnknownToken.selector);
        launchpad.spotPrice(address(0x1234));
        vm.expectRevert(ArcLaunchpad.UnknownToken.selector);
        launchpad.progressBps(address(0x1234));
        vm.expectRevert(ArcLaunchpad.UnknownToken.selector);
        launchpad.buy(address(0x1234), 1, 0);
        vm.expectRevert(ArcLaunchpad.UnknownToken.selector);
        launchpad.sell(address(0x1234), 1, 0);
        vm.expectRevert(); // index out of range
        launchpad.tokenAt(0);
    }

    // ------------------------------------------------------------ pre-created pair griefing

    function test_Griefing_PreCreatedPairIsReused() public {
        address predicted = vm.computeCreateAddress(address(launchpad), 1);
        vm.prank(attacker);
        address griefPair = factory.createPair(predicted, address(usdc), 30);

        address token = _create(creator, 0);
        assertEq(token, predicted);
        assertEq(_curve(token).pair, griefPair, "launchpad adopts the pre-created empty pair");
        assertEq(MemeToken(token).lockedPair(), griefPair);
        assertEq(launchpad.tokensLength(), 1);
    }

    function test_Griefing_PreCreatedPairStillGraduates() public {
        address predicted = vm.computeCreateAddress(address(launchpad), 1);
        vm.prank(attacker);
        address griefPair = factory.createPair(predicted, address(usdc), 30);
        // Attacker also tries to poison the pool with USDC and to sync it.
        usdc.mint(griefPair, 777e6);
        vm.expectRevert(ArcPair.UninitializedPair.selector);
        ArcPair(griefPair).sync();

        address token = _create(creator, 0);
        _graduate(alice, token);

        ArcPair p = ArcPair(griefPair);
        assertGt(p.totalSupply(), 0);
        // the donation was skimmed into the creator's fees, not into pool reserves
        uint256 usdcReserve = p.token0() == address(usdc) ? p.reserve0() : p.reserve1();
        assertEq(usdcReserve, TARGET, "reserve equals only curve USDC");
        // creator earns skimmed donation + fees (1% of trades; final-buy fee is whatever clamp implies)
        assertGe(launchpad.creatorFees(creator), 777e6);
    }

    function test_Griefing_PreCreatedOtherFeeTiersIrrelevant() public {
        address predicted = vm.computeCreateAddress(address(launchpad), 1);
        vm.startPrank(attacker);
        factory.createPair(predicted, address(usdc), 5);
        factory.createPair(predicted, address(usdc), 100);
        vm.stopPrank();
        address token = _create(creator, 0);
        assertEq(_curve(token).pair, factory.getPair(token, address(usdc), 30));
    }

    function test_Griefing_PairWithExistingLiquidityRejected() public {
        // A pair that already has LP supply must be refused. An attacker cannot normally
        // build this (the token does not exist yet), so we etch a mock at the predicted address.
        address predicted = vm.computeCreateAddress(address(launchpad), 1);
        MockERC20 m = new MockERC20("x", "x");
        vm.etch(predicted, address(m).code);
        address pairAddr = factory.createPair(predicted, address(usdc), 30);
        MockERC20(predicted).mint(pairAddr, 1_000_000e6);
        usdc.mint(pairAddr, 1_000_000e6);
        ArcPair(pairAddr).mint(attacker);
        assertGt(ArcPair(pairAddr).totalSupply(), 0);
        vm.etch(predicted, ""); // clear code so the CREATE can proceed

        vm.prank(creator);
        vm.expectRevert(ArcLaunchpad.InvalidPair.selector);
        launchpad.createToken("Meme", "MEME", "", 0, 0);
    }

    // ------------------------------------------------------------ MemeToken

    function test_MemeToken_ConstructorRejectsZeroPair() public {
        vm.expectRevert(MemeToken.InvalidPair.selector);
        new MemeToken("a", "b", address(0));
    }

    function test_MemeToken_MarkGraduatedOnlyLaunchpad() public {
        address token = _create(creator, 0);
        vm.prank(attacker);
        vm.expectRevert(MemeToken.OnlyLaunchpad.selector);
        MemeToken(token).markGraduated();
    }

    function test_MemeToken_MarkGraduatedTwiceReverts() public {
        address token = _create(creator, 0);
        vm.startPrank(address(launchpad));
        MemeToken(token).markGraduated();
        assertTrue(MemeToken(token).graduated());
        vm.expectRevert(MemeToken.AlreadyGraduated.selector);
        MemeToken(token).markGraduated();
        vm.stopPrank();
    }

    function test_MemeToken_TransferToLockedPairRevertsBeforeGraduation() public {
        address token = _create(creator, 0);
        address pair = _curve(token).pair;
        _buy(alice, token, 500e6);
        uint256 bal = MemeToken(token).balanceOf(alice);
        vm.startPrank(alice);
        vm.expectRevert(MemeToken.PairLocked.selector);
        MemeToken(token).transfer(pair, 1);
        MemeToken(token).approve(bob, bal);
        vm.stopPrank();
        vm.prank(bob);
        vm.expectRevert(MemeToken.PairLocked.selector);
        MemeToken(token).transferFrom(alice, pair, 1);
        // other recipients are fine
        vm.prank(alice);
        assertTrue(MemeToken(token).transfer(bob, 1));
    }
}
