// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {IUniswapV3Pool} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3FlashCallback} from
    "@uniswap/v3-core/contracts/interfaces/callback/IUniswapV3FlashCallback.sol";
import {IUniswapV3Factory} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Factory.sol";
import {ReentrancyGuard} from "./utils/ReentrancyGuard.sol";

/// @title Uniswap V3 Flash Loan Callback Handler
/// @author Agustin Acosta
/// @notice Demonstrates secure execution and callback handling of Uniswap V3 flash loans.
/// @dev Implements callback validation and precise repayment calculation to secure flash operations.
contract UniswapV3Flash is IUniswapV3FlashCallback, ReentrancyGuard {
    // ═══════════════════════════════════════════════════════════════════════
    // STORAGE
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice The Uniswap V3 Factory contract used to verify pool addresses
    IUniswapV3Factory public immutable FACTORY;

    // ═══════════════════════════════════════════════════════════════════════
    // CUSTOM ERRORS
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Thrown when the callback caller is not a verified Uniswap V3 pool.
    error UnauthorizedCallback();

    /// @notice Thrown when the pool address resolved from the factory is zero.
    error InvalidPool();

    /// @notice Thrown when the factory address constructor argument is zero.
    error ZeroAddress();

    /// @notice Thrown when both token borrow amounts are zero.
    error ZeroAmountDesired();

    // ═══════════════════════════════════════════════════════════════════════
    // EVENTS
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Emitted upon successful execution and repayment of a flash loan.
    event FlashLoanExecuted(
        address indexed pool,
        uint256 amount0,
        uint256 amount1,
        uint256 fee0,
        uint256 fee1
    );

    // ═══════════════════════════════════════════════════════════════════════
    // CONSTRUCTOR
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Initializes the flash loan contract with the Uniswap V3 Factory.
    /// @param _factory The address of the Uniswap V3 Factory contract.
    constructor(address _factory) {
        if (_factory == address(0)) {
            revert ZeroAddress();
        }
        FACTORY = IUniswapV3Factory(_factory);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // INITIATE FLASH LOAN
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Requests a flash loan from a verified Uniswap V3 pool.
    /// @dev Applies the nonReentrant modifier to lock this execution entrypoint.
    /// @param _token0 First token address of the target pool
    /// @param _token1 Second token address of the target pool
    /// @param _fee Pool fee tier of the target pool
    /// @param _amount0 Amount of token0 to borrow
    /// @param _amount1 Amount of token1 to borrow
    function flash(
        address _token0,
        address _token1,
        uint24 _fee,
        uint256 _amount0,
        uint256 _amount1
    ) external nonReentrant {
        if (_amount0 == 0 && _amount1 == 0) {
            revert ZeroAmountDesired();
        }

        address pool = FACTORY.getPool(_token0, _token1, _fee);
        if (pool == address(0)) {
            revert InvalidPool();
        }

        // Encode caller and borrowed amounts to decode in the callback
        bytes memory data = abi.encode(msg.sender, _amount0, _amount1);

        // Initiate the flash loan call on the pool
        IUniswapV3Pool(pool).flash(address(this), _amount0, _amount1, data);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // FLASH LOAN CALLBACK
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Callback function invoked by the Uniswap V3 Pool after transferring borrowed tokens.
    /// @dev Security is enforced by verifying the caller against the computed pool address.
    /// We do NOT use the nonReentrant modifier here because the callback represents a nested call
    /// from the Uniswap pool contract; sharing the same reentrancy status lock would cause reverts.
    /// @param _fee0 Owed protocol fee for token0
    /// @param _fee1 Owed protocol fee for token1
    /// @param _data Encoded payload containing the original caller and borrow amounts
    function uniswapV3FlashCallback(
        uint256 _fee0,
        uint256 _fee1,
        bytes calldata _data
    ) external override {
        // Decode caller and initial borrow amounts
        (, uint256 amount0, uint256 amount1) =
            abi.decode(_data, (address, uint256, uint256));

        // CRITICAL SECURITY CHECK: Verify caller is the legitimate pool recomputed via the factory
        IUniswapV3Pool pool = IUniswapV3Pool(msg.sender);
        address token0 = pool.token0();
        address token1 = pool.token1();
        uint24 poolFee = pool.fee();

        address expectedPool = FACTORY.getPool(token0, token1, poolFee);
        if (msg.sender != expectedPool) {
            revert UnauthorizedCallback();
        }

        // ── YOUR FLASH LOAN LOGIC GOES HERE ──
        // (Arbitrage, liquidations, refinancing, etc.)
        // At this point, the contract has received the flash loan balances.

        // Calculate precise repayment amounts (borrowed principal + fee)
        uint256 repayAmount0 = amount0 + _fee0;
        uint256 repayAmount1 = amount1 + _fee1;

        // Perform exact repayments instead of draining the contract's entire balance
        if (repayAmount0 > 0) {
            IERC20(token0).transfer(msg.sender, repayAmount0);
        }
        if (repayAmount1 > 0) {
            IERC20(token1).transfer(msg.sender, repayAmount1);
        }

        emit FlashLoanExecuted(msg.sender, amount0, amount1, _fee0, _fee1);
    }
}
