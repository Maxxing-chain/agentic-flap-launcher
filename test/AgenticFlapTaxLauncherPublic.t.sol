// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {AgenticFlapTaxLauncherPublic} from "../src/AgenticFlapTaxLauncherPublic.sol";
import {IFlapPortalV6} from "../src/interfaces/IFlapPortalV6.sol";

contract PublicMockERC20 is ERC20 {
    constructor(string memory name_, string memory symbol_) ERC20(name_, symbol_) {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract PublicFeeOnTransferERC20 is PublicMockERC20 {
    constructor() PublicMockERC20("Fee token", "FEE") {}

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 100;
            super._update(from, address(0xFEE), fee);
            super._update(from, to, value - fee);
        } else {
            super._update(from, to, value);
        }
    }
}

contract PublicMockCreatedToken is ERC20 {
    constructor() ERC20("Created token", "CREATED") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract PublicMockFlapPortal is IFlapPortalV6 {
    using SafeERC20 for IERC20;

    error ForcedRevert();

    uint256 public constant CREATOR_ALLOCATION = 50_000 ether;

    address public lastCreator;
    address public lastBeneficiary;
    bytes32 public lastConfigHash;
    uint256 public lastValue;
    uint256 public quoteAmountToPull = type(uint256).max;
    uint256 public nativeRefund;
    bool public shouldRevert;

    function setQuoteAmountToPull(uint256 amount) external {
        quoteAmountToPull = amount;
    }

    function setNativeRefund(uint256 amount) external {
        nativeRefund = amount;
    }

    function setShouldRevert(bool value) external {
        shouldRevert = value;
    }

    function newTokenV6(NewTokenV6Params calldata params) external payable returns (address token) {
        if (shouldRevert) revert ForcedRevert();

        lastCreator = msg.sender;
        lastBeneficiary = params.beneficiary;
        lastConfigHash = keccak256(abi.encode(params));
        lastValue = msg.value;

        if (params.quoteToken != address(0)) {
            uint256 amountToPull = quoteAmountToPull == type(uint256).max ? params.quoteAmt : quoteAmountToPull;
            if (amountToPull != 0) IERC20(params.quoteToken).safeTransferFrom(msg.sender, address(this), amountToPull);
        }

        PublicMockCreatedToken createdToken = new PublicMockCreatedToken();
        createdToken.mint(msg.sender, CREATOR_ALLOCATION);
        token = address(createdToken);

        if (nativeRefund != 0) payable(msg.sender).transfer(nativeRefund);
    }
}

contract AgenticFlapTaxLauncherPublicTest is Test {
    uint256 internal constant CREATION_FEE = 0.01 ether;
    uint256 internal constant PORTAL_VALUE = 1 gwei;
    uint256 internal constant EXECUTOR_FUNDING = 0.0005 ether;

    address internal agenticWallet = makeAddr("agenticWallet");
    address internal secondAgenticWallet = makeAddr("secondAgenticWallet");
    address internal deployer = makeAddr("deployer");
    address internal keeper = makeAddr("keeper");
    address internal outsider = makeAddr("outsider");

    PublicMockERC20 internal quoteToken;
    PublicMockFlapPortal internal portal;
    AgenticFlapTaxLauncherPublic internal launcher;

    function setUp() public {
        quoteToken = new PublicMockERC20("Quote token", "QUOTE");
        portal = new PublicMockFlapPortal();

        vm.prank(deployer);
        launcher = new AgenticFlapTaxLauncherPublic(portal);

        quoteToken.mint(agenticWallet, 1_000_000 ether);
        quoteToken.mint(secondAgenticWallet, 1_000_000 ether);
        vm.prank(agenticWallet);
        quoteToken.approve(address(launcher), type(uint256).max);
        vm.prank(secondAgenticWallet);
        quoteToken.approve(address(launcher), type(uint256).max);

        vm.deal(agenticWallet, 100 ether);
        vm.deal(secondAgenticWallet, 100 ether);
        vm.deal(keeper, 1 ether);
        vm.deal(outsider, 1 ether);
        vm.deal(deployer, 0);
    }

    function test_RequestLaunchLocksAllNativeIncludingBounty() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        bytes32 configHash = keccak256(abi.encode(params));
        uint256 nativeBefore = agenticWallet.balance;

        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);

        assertEq(requestId, 1);
        assertEq(agenticWallet.balance, nativeBefore - CREATION_FEE - PORTAL_VALUE - EXECUTOR_FUNDING);
        assertEq(keeper.balance, 1 ether);
        assertEq(address(launcher).balance, CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(launcher.pendingNative(), CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(launcher.feeRecipient(), deployer);
        assertEq(quoteToken.balanceOf(address(launcher)), 0);
        assertEq(quoteToken.balanceOf(agenticWallet), 1_000_000 ether);

        (
            address requester,
            bytes32 storedHash,
            address storedQuoteToken,
            uint256 quoteAmount,
            uint256 portalValue,
            uint256 executorFunding,
            uint64 cancelAfter,
            AgenticFlapTaxLauncherPublic.RequestStatus status
        ) = launcher.requests(requestId);

        assertEq(requester, agenticWallet);
        assertEq(storedHash, configHash);
        assertEq(storedQuoteToken, address(quoteToken));
        assertEq(quoteAmount, params.quoteAmt);
        assertEq(portalValue, PORTAL_VALUE);
        assertEq(executorFunding, EXECUTOR_FUNDING);
        assertEq(cancelAfter, block.timestamp + launcher.CANCEL_DELAY());
        assertEq(uint8(status), uint8(AgenticFlapTaxLauncherPublic.RequestStatus.PENDING));
    }

    function test_AnyoneCanExecuteCommittedLaunchAndReceiveBounty() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        uint256 quoteBefore = quoteToken.balanceOf(agenticWallet);
        uint256 keeperBefore = keeper.balance;

        vm.prank(keeper);
        address token = launcher.executeLaunch(requestId, params);

        assertEq(portal.lastCreator(), address(launcher));
        assertEq(portal.lastBeneficiary(), agenticWallet);
        assertEq(portal.lastConfigHash(), keccak256(abi.encode(params)));
        assertEq(portal.lastValue(), PORTAL_VALUE);
        assertEq(quoteToken.balanceOf(agenticWallet), quoteBefore - params.quoteAmt);
        assertEq(quoteToken.balanceOf(address(portal)), params.quoteAmt);
        assertEq(quoteToken.balanceOf(address(launcher)), 0);
        assertEq(quoteToken.allowance(address(launcher), address(portal)), 0);
        assertEq(IERC20(token).balanceOf(agenticWallet), portal.CREATOR_ALLOCATION());
        assertEq(IERC20(token).balanceOf(address(launcher)), 0);
        assertEq(address(launcher).balance, CREATION_FEE);
        assertEq(launcher.pendingNative(), 0);
        assertEq(launcher.accruedCreationFees(), CREATION_FEE);
        assertEq(keeper.balance, keeperBefore + EXECUTOR_FUNDING);

        (,,,,,,, AgenticFlapTaxLauncherPublic.RequestStatus status) = launcher.requests(requestId);
        assertEq(uint8(status), uint8(AgenticFlapTaxLauncherPublic.RequestStatus.EXECUTED));
    }

    function test_OutsiderCannotChangeCommittedParams() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        bytes32 expectedHash = keccak256(abi.encode(params));
        params.symbol = "tampered";
        bytes32 actualHash = keccak256(abi.encode(params));

        vm.expectRevert(
            abi.encodeWithSelector(AgenticFlapTaxLauncherPublic.ConfigHashMismatch.selector, expectedHash, actualHash)
        );
        vm.prank(outsider);
        launcher.executeLaunch(requestId, params);

        (,,,,,,, AgenticFlapTaxLauncherPublic.RequestStatus status) = launcher.requests(requestId);
        assertEq(uint8(status), uint8(AgenticFlapTaxLauncherPublic.RequestStatus.PENDING));
        assertEq(address(launcher).balance, CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
    }

    function test_RequesterCanCancelAfterDelayAndRecoverBountyToo() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 nativeBefore = agenticWallet.balance;
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        (,,,,,, uint64 cancelAfter,) = launcher.requests(requestId);
        vm.warp(cancelAfter);

        vm.prank(agenticWallet);
        uint256 refunded = launcher.cancelLaunch(requestId);

        assertEq(refunded, CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(agenticWallet.balance, nativeBefore);
        assertEq(address(launcher).balance, 0);
        assertEq(launcher.pendingNative(), 0);
        assertEq(launcher.accruedCreationFees(), 0);
        (,,,,,,, AgenticFlapTaxLauncherPublic.RequestStatus status) = launcher.requests(requestId);
        assertEq(uint8(status), uint8(AgenticFlapTaxLauncherPublic.RequestStatus.CANCELLED));
    }

    function test_CannotCancelBeforeDelay() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        (,,,,,, uint64 cancelAfter,) = launcher.requests(requestId);

        vm.expectRevert(
            abi.encodeWithSelector(
                AgenticFlapTaxLauncherPublic.CancellationNotReady.selector, cancelAfter, block.timestamp
            )
        );
        vm.prank(agenticWallet);
        launcher.cancelLaunch(requestId);
    }

    function test_PortalRevertKeepsRequestAndFundsRetryable() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        uint256 quoteBefore = quoteToken.balanceOf(agenticWallet);
        portal.setShouldRevert(true);

        vm.expectRevert(PublicMockFlapPortal.ForcedRevert.selector);
        vm.prank(keeper);
        launcher.executeLaunch(requestId, params);

        assertEq(quoteToken.balanceOf(agenticWallet), quoteBefore);
        assertEq(quoteToken.balanceOf(address(launcher)), 0);
        assertEq(address(launcher).balance, CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(launcher.pendingNative(), CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(launcher.accruedCreationFees(), 0);
        (,,,,,,, AgenticFlapTaxLauncherPublic.RequestStatus status) = launcher.requests(requestId);
        assertEq(uint8(status), uint8(AgenticFlapTaxLauncherPublic.RequestStatus.PENDING));
    }

    function test_WithdrawFeesCannotTouchAnotherPendingRequest() public {
        IFlapPortalV6.NewTokenV6Params memory first = _validParams(agenticWallet, address(quoteToken));
        IFlapPortalV6.NewTokenV6Params memory second = _validParams(secondAgenticWallet, address(quoteToken));
        second.salt = keccak256("second-request");
        uint256 firstId = _request(agenticWallet, first, EXECUTOR_FUNDING);
        _request(secondAgenticWallet, second, EXECUTOR_FUNDING);

        vm.prank(keeper);
        launcher.executeLaunch(firstId, first);

        uint256 deployerBefore = deployer.balance;
        vm.prank(deployer);
        uint256 withdrawn = launcher.withdrawCreationFees();

        assertEq(withdrawn, CREATION_FEE);
        assertEq(deployer.balance, deployerBefore + CREATION_FEE);
        assertEq(address(launcher).balance, CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(launcher.pendingNative(), CREATION_FEE + PORTAL_VALUE + EXECUTOR_FUNDING);
        assertEq(launcher.accruedCreationFees(), 0);
    }

    function test_OnlyFeeRecipientCanWithdrawFees() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        vm.prank(keeper);
        launcher.executeLaunch(requestId, params);

        vm.expectRevert(abi.encodeWithSelector(AgenticFlapTaxLauncherPublic.UnauthorizedFeeWithdrawal.selector, outsider));
        vm.prank(outsider);
        launcher.withdrawCreationFees();
    }

    function test_RefundsUnusedQuoteAndPortalNativeToAgentic() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        uint256 quotePulled = params.quoteAmt / 2;
        uint256 nativeRefund = PORTAL_VALUE / 2;
        portal.setQuoteAmountToPull(quotePulled);
        portal.setNativeRefund(nativeRefund);
        vm.deal(address(portal), nativeRefund);
        uint256 nativeBefore = agenticWallet.balance;
        uint256 quoteBefore = quoteToken.balanceOf(agenticWallet);
        uint256 keeperBefore = keeper.balance;

        vm.prank(keeper);
        launcher.executeLaunch(requestId, params);

        assertEq(agenticWallet.balance, nativeBefore + nativeRefund);
        assertEq(quoteToken.balanceOf(agenticWallet), quoteBefore - quotePulled);
        assertEq(address(launcher).balance, CREATION_FEE);
        assertEq(keeper.balance, keeperBefore + EXECUTOR_FUNDING);
    }

    function test_InvalidBeneficiaryCommittedByRequesterCannotExecute() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(outsider, address(quoteToken));
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);

        vm.expectRevert(
            abi.encodeWithSelector(AgenticFlapTaxLauncherPublic.InvalidBeneficiary.selector, outsider, agenticWallet)
        );
        vm.prank(keeper);
        launcher.executeLaunch(requestId, params);
    }

    function test_FeeOnTransferQuoteCannotExecute() public {
        PublicFeeOnTransferERC20 feeToken = new PublicFeeOnTransferERC20();
        feeToken.mint(agenticWallet, 100 ether);
        vm.prank(agenticWallet);
        feeToken.approve(address(launcher), type(uint256).max);
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(feeToken));
        params.quoteAmt = 100 ether;
        params.dividendToken = address(feeToken);
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);

        vm.expectRevert(
            abi.encodeWithSelector(AgenticFlapTaxLauncherPublic.QuoteTransferMismatch.selector, 100 ether, 99 ether)
        );
        vm.prank(keeper);
        launcher.executeLaunch(requestId, params);
    }

    function test_ConstructorRejectsInvalidPortal() public {
        vm.expectRevert(AgenticFlapTaxLauncherPublic.InvalidPortal.selector);
        new AgenticFlapTaxLauncherPublic(IFlapPortalV6(address(0)));

        vm.expectRevert(AgenticFlapTaxLauncherPublic.InvalidPortal.selector);
        new AgenticFlapTaxLauncherPublic(IFlapPortalV6(outsider));
    }

    function test_NativeQuoteLaunchPaysKeeperAndLeavesFee() public {
        IFlapPortalV6.NewTokenV6Params memory params = _validParams(agenticWallet, address(0));
        params.quoteAmt = PORTAL_VALUE;
        params.dividendToken = address(0);
        uint256 requestId = _request(agenticWallet, params, EXECUTOR_FUNDING);
        uint256 keeperBefore = keeper.balance;

        vm.prank(outsider);
        address token = launcher.executeLaunch(requestId, params);

        assertEq(portal.lastBeneficiary(), agenticWallet);
        assertEq(IERC20(token).balanceOf(agenticWallet), portal.CREATOR_ALLOCATION());
        assertEq(address(launcher).balance, CREATION_FEE);
        assertEq(outsider.balance, 1 ether + EXECUTOR_FUNDING);
        assertEq(keeper.balance, keeperBefore);
    }

    function _request(address requester, IFlapPortalV6.NewTokenV6Params memory params, uint256 executorFunding)
        internal
        returns (uint256 requestId)
    {
        bytes32 configHash = keccak256(abi.encode(params));
        vm.prank(requester);
        requestId = launcher.requestLaunch{value: CREATION_FEE + PORTAL_VALUE + executorFunding}(
            configHash, params.quoteToken, params.quoteAmt, PORTAL_VALUE, executorFunding
        );
    }

    function _validParams(address beneficiary, address quoteTokenAddress)
        internal
        pure
        returns (IFlapPortalV6.NewTokenV6Params memory params)
    {
        params = IFlapPortalV6.NewTokenV6Params({
            name: "saucecoin",
            symbol: "sauce",
            meta: "bafkreidal62lrxqrecdxcwh2n54khhtxmhmrms6msnk6c3awv36dtpzapy",
            dexThresh: IFlapPortalV6.DexThreshType.FOUR_FIFTHS,
            salt: keccak256("v3-test-salt"),
            migratorType: IFlapPortalV6.MigratorType.V2_MIGRATOR,
            quoteToken: quoteTokenAddress,
            quoteAmt: 0.03 ether,
            beneficiary: beneficiary,
            permitData: hex"",
            extensionID: bytes32(0),
            extensionData: hex"",
            dexId: IFlapPortalV6.DEXId.DEX0,
            lpFeeProfile: IFlapPortalV6.V3LPFeeProfile.LP_FEE_PROFILE_STANDARD,
            buyTaxRate: 100,
            sellTaxRate: 100,
            taxDuration: uint64(100 * 365 days),
            antiFarmerDuration: uint64(30 days),
            mktBps: 0,
            deflationBps: 0,
            dividendBps: 10_000,
            lpBps: 0,
            minimumShareBalance: 10_000 ether,
            dividendToken: quoteTokenAddress,
            commissionReceiver: address(0),
            tokenVersion: IFlapPortalV6.TokenVersion.TOKEN_TAXED_V3
        });
    }
}
