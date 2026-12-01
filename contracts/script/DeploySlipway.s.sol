// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {ArcFactory} from "../ArcFactory.sol";
import {ArcStableFactory} from "../ArcStableFactory.sol";
import {ArcRouterV2} from "../ArcRouterV2.sol";
import {ArcLaunchpad} from "../ArcLaunchpad.sol";

/// @notice Deploys the full Slipway system: both pool factories, the router and the launchpad.
///
/// The signer comes from the command line (`--private-key $PRIVATE_KEY`, `--account`, or `--ledger`).
/// Nothing is broadcast unless you pass `--broadcast`.
///
/// Required env vars (no defaults on purpose, you must decide each value):
///   EXPECTED_CHAIN_ID        - the chain id you intend to deploy to; the script reverts on any other chain
///   USDC_ADDRESS             - the ERC-20 USDC address on that chain (6 decimals)
///   GRADUATION_TARGET_USDC   - raw USDC (6 decimals) a coin must raise to graduate; must be divisible by 4
///                              (100 USDC = 100000000)
contract DeploySlipway is Script {
    function run() external {
        require(block.chainid == vm.envUint("EXPECTED_CHAIN_ID"), "DeploySlipway: unexpected chain id");

        address usdc = vm.envAddress("USDC_ADDRESS");
        uint256 target = vm.envUint("GRADUATION_TARGET_USDC");
        require(usdc.code.length > 0, "DeploySlipway: USDC_ADDRESS has no code on this chain");
        require(target > 0 && target % 4 == 0, "DeploySlipway: bad graduation target");

        vm.startBroadcast();
        ArcFactory factory = new ArcFactory();
        ArcStableFactory stableFactory = new ArcStableFactory();
        ArcRouterV2 router = new ArcRouterV2(address(factory), address(stableFactory));
        ArcLaunchpad launchpad = new ArcLaunchpad(usdc, address(factory), target);
        vm.stopBroadcast();

        console.log("Chain id:           ", block.chainid);
        console.log("ArcFactory:         ", address(factory));
        console.log("ArcStableFactory:   ", address(stableFactory));
        console.log("ArcRouterV2:        ", address(router));
        console.log("ArcLaunchpad:       ", address(launchpad));
        console.log("Graduation target:  ", target);
    }
}
