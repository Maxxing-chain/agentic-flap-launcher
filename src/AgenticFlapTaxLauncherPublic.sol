// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IFlapPortalV6} from "./interfaces/IFlapPortalV6.sol";

/// @title Public Agentic Flap Tax Launcher
/// @notice Permissionless two-step Flap Tax V3 launch: any Agentic Wallet can request, any
///         executor can finish the high-gas Portal call for the exact hashed parameters.
/// @dev Unlike the author's V3, there is no immutable operator. Executor gas bounty stays locked
///      until a successful execute, then is paid to `msg.sender`. Creation fees go to the deployer.
contract AgenticFlapTaxLauncherPublic is ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant CREATION_FEE = 0.01 ether;
    uint64 public constant CANCEL_DELAY = 1 hours;
    uint256 internal constant BPS_DENOMINATOR = 10_000;

    enum RequestStatus {
        NONE,
        PENDING,
        EXECUTED,
        CANCELLED
    }

    struct LaunchRequest {
        address requester;
        bytes32 configHash;
        address quoteToken;
        uint256 quoteAmount;
        uint256 portalValue;
        uint256 executorFunding;
        uint64 cancelAfter;
        RequestStatus status;
    }

    IFlapPortalV6 public immutable portal;
    address public immutable feeRecipient;

    uint256 public nextRequestId = 1;
    uint256 public pendingNative;
    uint256 public accruedCreationFees;

    mapping(uint256 requestId => LaunchRequest request) public requests;

    error InvalidPortal();
    error InvalidConfigHash();
    error InvalidNativeValue(uint256 expected, uint256 provided);
    error UnauthorizedFeeWithdrawal(address caller);
    error UnauthorizedRequester(address caller, address requester);
    error RequestNotPending(uint256 requestId, RequestStatus status);
    error ConfigHashMismatch(bytes32 expected, bytes32 actual);
    error QuoteConfigMismatch(address quoteToken, uint256 quoteAmount);
    error CancellationNotReady(uint256 availableAt, uint256 currentTime);
    error InvalidBeneficiary(address beneficiary, address requester);
    error UnsupportedTokenVersion(IFlapPortalV6.TokenVersion tokenVersion);
    error UnsupportedMigrator(IFlapPortalV6.MigratorType migratorType);
    error PermitDataNotSupported();
    error InvalidTaxRates(uint16 buyTaxRate, uint16 sellTaxRate);
    error InvalidAllocation(uint256 totalBps);
    error InvalidCommissionReceiver(address commissionReceiver, address requester);
    error QuoteTransferMismatch(uint256 expected, uint256 received);
    error NativeAccountingMismatch(uint256 expectedMinimum, uint256 actual);
    error InvalidCreatedToken(address token);
    error NativeTransferFailed(address recipient, uint256 amount);

    event LaunchRequested(
        uint256 indexed requestId,
        address indexed agenticWallet,
        bytes32 indexed configHash,
        address quoteToken,
        uint256 quoteAmount,
        uint256 portalValue,
        uint256 executorFunding,
        uint64 cancelAfter
    );
    event AgenticTokenLaunched(
        uint256 indexed requestId,
        address indexed agenticWallet,
        address indexed token,
        bytes32 configHash,
        bytes32 salt,
        address quoteToken,
        uint256 quoteAmount,
        uint256 portalValue,
        uint256 creationFee,
        uint256 creatorAllocationForwarded
    );
    event ExecutorPaid(uint256 indexed requestId, address indexed executor, uint256 amount);
    event LaunchCancelled(uint256 indexed requestId, address indexed agenticWallet, uint256 nativeRefund);
    event CreationFeesWithdrawn(address indexed recipient, uint256 amount);

    constructor(IFlapPortalV6 portal_) {
        if (address(portal_) == address(0) || address(portal_).code.length == 0) revert InvalidPortal();

        portal = portal_;
        feeRecipient = msg.sender;
    }

    /// @notice Commits an exact launch configuration and locks native costs in this contract.
    /// @dev Send exactly `CREATION_FEE + portalValue + executorFunding`. Bounty is not paid until
    ///      a successful `executeLaunch`. ERC-20 quote tokens stay in the requester until then.
    function requestLaunch(
        bytes32 configHash,
        address quoteToken,
        uint256 quoteAmount,
        uint256 portalValue,
        uint256 executorFunding
    ) external payable nonReentrant returns (uint256 requestId) {
        if (configHash == bytes32(0)) revert InvalidConfigHash();

        uint256 expectedValue = CREATION_FEE + portalValue + executorFunding;
        if (msg.value != expectedValue) revert InvalidNativeValue(expectedValue, msg.value);

        requestId = nextRequestId++;
        uint64 cancelAfter = uint64(block.timestamp + CANCEL_DELAY);
        requests[requestId] = LaunchRequest({
            requester: msg.sender,
            configHash: configHash,
            quoteToken: quoteToken,
            quoteAmount: quoteAmount,
            portalValue: portalValue,
            executorFunding: executorFunding,
            cancelAfter: cancelAfter,
            status: RequestStatus.PENDING
        });
        pendingNative += expectedValue;

        emit LaunchRequested(
            requestId, msg.sender, configHash, quoteToken, quoteAmount, portalValue, executorFunding, cancelAfter
        );
    }

    /// @notice Anyone may execute a pending request. Parameters must match the committed hash.
    /// @dev Executor cannot change requester, beneficiary, quote, or any hashed Flap field.
    ///      Successful executors receive the locked `executorFunding` bounty.
    function executeLaunch(uint256 requestId, IFlapPortalV6.NewTokenV6Params calldata params)
        external
        nonReentrant
        returns (address token)
    {
        LaunchRequest storage stored = requests[requestId];
        if (stored.status != RequestStatus.PENDING) revert RequestNotPending(requestId, stored.status);

        LaunchRequest memory request = stored;
        bytes32 actualConfigHash = hashLaunchParams(params);
        if (actualConfigHash != request.configHash) {
            revert ConfigHashMismatch(request.configHash, actualConfigHash);
        }
        if (params.quoteToken != request.quoteToken || params.quoteAmt != request.quoteAmount) {
            revert QuoteConfigMismatch(params.quoteToken, params.quoteAmt);
        }
        _validate(params, request.requester);

        stored.status = RequestStatus.EXECUTED;
        pendingNative -= CREATION_FEE + request.portalValue + request.executorFunding;
        accruedCreationFees += CREATION_FEE;

        uint256 nativeBalanceBefore = address(this).balance;
        uint256 quoteBalanceBefore;
        IERC20 quoteToken;

        if (request.quoteToken != address(0)) {
            quoteToken = IERC20(request.quoteToken);
            quoteBalanceBefore = quoteToken.balanceOf(address(this));

            if (request.quoteAmount != 0) {
                quoteToken.safeTransferFrom(request.requester, address(this), request.quoteAmount);
                uint256 received = quoteToken.balanceOf(address(this)) - quoteBalanceBefore;
                if (received != request.quoteAmount) {
                    revert QuoteTransferMismatch(request.quoteAmount, received);
                }
                quoteToken.forceApprove(address(portal), request.quoteAmount);
            }
        }

        token = portal.newTokenV6{value: request.portalValue}(params);

        if (token == address(0) || token.code.length == 0) revert InvalidCreatedToken(token);

        if (request.quoteToken != address(0)) {
            if (request.quoteAmount != 0) quoteToken.forceApprove(address(portal), 0);

            uint256 quoteBalanceAfter = quoteToken.balanceOf(address(this));
            if (quoteBalanceAfter > quoteBalanceBefore) {
                quoteToken.safeTransfer(request.requester, quoteBalanceAfter - quoteBalanceBefore);
            }
        }

        uint256 creatorAllocation = IERC20(token).balanceOf(address(this));
        if (creatorAllocation != 0) IERC20(token).safeTransfer(request.requester, creatorAllocation);

        uint256 expectedNativeBalance = nativeBalanceBefore - request.portalValue;
        uint256 nativeBalanceAfter = address(this).balance;
        if (nativeBalanceAfter < expectedNativeBalance) {
            revert NativeAccountingMismatch(expectedNativeBalance, nativeBalanceAfter);
        }

        uint256 nativeRefund = nativeBalanceAfter - expectedNativeBalance;
        if (nativeRefund != 0) _sendNative(request.requester, nativeRefund);
        if (request.executorFunding != 0) {
            _sendNative(msg.sender, request.executorFunding);
            emit ExecutorPaid(requestId, msg.sender, request.executorFunding);
        }

        _emitTokenLaunched(requestId, request, token, params.salt, creatorAllocation);
    }

    /// @notice Cancels an unexecuted request after the safety delay and refunds all locked native.
    function cancelLaunch(uint256 requestId) external nonReentrant returns (uint256 nativeRefund) {
        LaunchRequest storage stored = requests[requestId];
        if (stored.status != RequestStatus.PENDING) revert RequestNotPending(requestId, stored.status);
        if (msg.sender != stored.requester) revert UnauthorizedRequester(msg.sender, stored.requester);
        if (block.timestamp < stored.cancelAfter) revert CancellationNotReady(stored.cancelAfter, block.timestamp);

        stored.status = RequestStatus.CANCELLED;
        nativeRefund = CREATION_FEE + stored.portalValue + stored.executorFunding;
        pendingNative -= nativeRefund;
        _sendNative(stored.requester, nativeRefund);

        emit LaunchCancelled(requestId, stored.requester, nativeRefund);
    }

    /// @notice Withdraws only fees from successful launches to the immutable deployer.
    function withdrawCreationFees() external nonReentrant returns (uint256 amount) {
        if (msg.sender != feeRecipient) revert UnauthorizedFeeWithdrawal(msg.sender);

        amount = accruedCreationFees;
        accruedCreationFees = 0;
        if (amount != 0) _sendNative(feeRecipient, amount);

        emit CreationFeesWithdrawn(feeRecipient, amount);
    }

    function hashLaunchParams(IFlapPortalV6.NewTokenV6Params calldata params) public pure returns (bytes32) {
        return keccak256(abi.encode(params));
    }

    receive() external payable {}

    function _validate(IFlapPortalV6.NewTokenV6Params calldata params, address requester) internal pure {
        if (params.beneficiary != requester) revert InvalidBeneficiary(params.beneficiary, requester);
        if (params.tokenVersion != IFlapPortalV6.TokenVersion.TOKEN_TAXED_V3) {
            revert UnsupportedTokenVersion(params.tokenVersion);
        }
        if (params.migratorType != IFlapPortalV6.MigratorType.V2_MIGRATOR) {
            revert UnsupportedMigrator(params.migratorType);
        }
        if (params.permitData.length != 0) revert PermitDataNotSupported();
        if (
            (params.buyTaxRate == 0 && params.sellTaxRate == 0) || params.buyTaxRate > BPS_DENOMINATOR
                || params.sellTaxRate > BPS_DENOMINATOR
        ) {
            revert InvalidTaxRates(params.buyTaxRate, params.sellTaxRate);
        }

        uint256 totalBps = uint256(params.mktBps) + params.deflationBps + params.dividendBps + params.lpBps;
        if (totalBps != BPS_DENOMINATOR) revert InvalidAllocation(totalBps);
        if (params.commissionReceiver != address(0) && params.commissionReceiver != requester) {
            revert InvalidCommissionReceiver(params.commissionReceiver, requester);
        }
    }

    function _emitTokenLaunched(
        uint256 requestId,
        LaunchRequest memory request,
        address token,
        bytes32 salt,
        uint256 creatorAllocation
    ) internal {
        emit AgenticTokenLaunched(
            requestId,
            request.requester,
            token,
            request.configHash,
            salt,
            request.quoteToken,
            request.quoteAmount,
            request.portalValue,
            CREATION_FEE,
            creatorAllocation
        );
    }

    function _sendNative(address recipient, uint256 amount) internal {
        (bool success,) = payable(recipient).call{value: amount}("");
        if (!success) revert NativeTransferFailed(recipient, amount);
    }
}
