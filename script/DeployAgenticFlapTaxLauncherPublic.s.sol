// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console2} from "forge-std/Script.sol";

import {AgenticFlapTaxLauncherPublic} from "../src/AgenticFlapTaxLauncherPublic.sol";
import {IFlapPortalV6} from "../src/interfaces/IFlapPortalV6.sol";

contract DeployAgenticFlapTaxLauncherPublic is Script {
    address internal constant DEFAULT_FLAP_PORTAL = 0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0;

    function run() external returns (AgenticFlapTaxLauncherPublic launcher) {
        address flapPortal = vm.envOr("FLAP_PORTAL", DEFAULT_FLAP_PORTAL);

        vm.startBroadcast();
        launcher = new AgenticFlapTaxLauncherPublic(IFlapPortalV6(flapPortal));
        vm.stopBroadcast();

        console2.log("AgenticFlapTaxLauncherPublic", address(launcher));
        console2.log("Fee Recipient", launcher.feeRecipient());
        console2.log("Flap Portal", flapPortal);
        console2.log("Creation Fee", launcher.CREATION_FEE());
        console2.log("Cancel Delay", launcher.CANCEL_DELAY());
    }
}
