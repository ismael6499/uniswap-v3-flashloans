// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";
import {ReentrancyGuard} from "../../src/utils/ReentrancyGuard.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {IUniswapV3Pool} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3Factory} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Factory.sol";

/// @title UniswapV3FlashTest
/// @author Agustin Acosta
/// @notice Fork tests on Ethereum mainnet validating single-token and dual-token Uniswap V3 flash loans.
contract UniswapV3FlashTest is Test {
    // ─── Mainnet Addresses ───────────────────────
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;

    address constant FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;

    // ─── Fee Tiers ───────────────────────────────
    uint24 constant FEE_MEDIUM = 3000; // 0.30%

    // ─── Contracts ───────────────────────────────
    UniswapV3Flash flashContract;

    // ─── Setup ───────────────────────────────────
    function setUp() public {
        flashContract = new UniswapV3Flash(FACTORY);
    }

    // ═════════════════════════════════════════════════════════════════════
    // SUCCESS TESTS
    // ═════════════════════════════════════════════════════════════════════

    /// @notice Execute single token flash loan: borrow USDC and repay exact borrowed + fee
    function test_FlashLoanAndRepay_Success() public {
        uint256 borrowAmount = 1_000_000e6; // Borrow 1M USDC

        address pool = IUniswapV3Factory(FACTORY).getPool(USDC, WETH, FEE_MEDIUM);
        uint24 poolFee = IUniswapV3Pool(pool).fee();
        uint256 expectedFee = (borrowAmount * poolFee) / 1_000_000;

        // Pre-fund the contract to cover the fee
        deal(USDC, address(flashContract), expectedFee);

        // Execute flash loan (USDC is token0 in USDC/WETH pool since USDC < WETH)
        flashContract.flash(USDC, WETH, FEE_MEDIUM, borrowAmount, 0);

        console2.log("Flash loan succeeded. Borrowed USDC:", borrowAmount / 1e6, "Fee:", expectedFee / 1e6);
    }

    /// @notice Execute dual token flash loan: borrow both USDC and WETH, repay exact amounts
    function test_FlashLoanBothTokens_Success() public {
        uint256 borrowUsdc = 100_000e6;
        uint256 borrowWeth = 10e18;

        address pool = IUniswapV3Factory(FACTORY).getPool(USDC, WETH, FEE_MEDIUM);
        uint24 poolFee = IUniswapV3Pool(pool).fee();

        uint256 feeUsdc = (borrowUsdc * poolFee) / 1_000_000;
        uint256 feeWeth = (borrowWeth * poolFee) / 1_000_000;

        // Pre-fund the contract to cover fees
        deal(USDC, address(flashContract), feeUsdc);
        deal(WETH, address(flashContract), feeWeth);

        flashContract.flash(USDC, WETH, FEE_MEDIUM, borrowUsdc, borrowWeth);

        console2.log("Dual flash loan succeeded. USDC fee:", feeUsdc, "WETH fee:", feeWeth);
    }

    // ═════════════════════════════════════════════════════════════════════
    // REVERT TESTS
    // ═════════════════════════════════════════════════════════════════════

    /// @notice Verify constructor reverts if zero address is passed
    function test_RevertWhen_ConstructorZeroAddress() public {
        vm.expectRevert(UniswapV3Flash.ZeroAddress.selector);
        new UniswapV3Flash(address(0));
    }

    /// @notice Verify flash reverts on zero borrow amounts
    function test_RevertWhen_ZeroBorrowAmounts() public {
        vm.expectRevert(UniswapV3Flash.ZeroAmountDesired.selector);
        flashContract.flash(USDC, WETH, FEE_MEDIUM, 0, 0);
    }

    /// @notice Verify flash loan reverts if pool does not exist
    function test_RevertWhen_FlashLoanInvalidPool() public {
        vm.expectRevert(UniswapV3Flash.InvalidPool.selector);
        // Pool WETH/WETH with 0.30% fee tier does not exist
        flashContract.flash(WETH, WETH, FEE_MEDIUM, 1e18, 0);
    }

    /// @notice Verify callback reverts if called directly by an unauthorized address
    function test_RevertWhen_UnauthorizedCallbackCaller() public {
        FakePool fakePool = new FakePool(USDC, WETH, FEE_MEDIUM);
        bytes memory fakeData = abi.encode(address(this), 1000, 1000);

        vm.prank(address(fakePool));
        vm.expectRevert(UniswapV3Flash.UnauthorizedCallback.selector);
        flashContract.uniswapV3FlashCallback(10, 10, fakeData);
    }

    /// @notice Verify ReentrancyGuard triggers a revert on reentrant flash attempts
    function test_RevertWhen_FlashReentrantCall() public {
        ReentrantFlashToken reentrantToken = new ReentrantFlashToken();
        MockPoolForReentrancy mockPool = new MockPoolForReentrancy(address(reentrantToken), address(0), FEE_MEDIUM);
        MockFactoryForReentrancy mockFactory = new MockFactoryForReentrancy(address(mockPool));

        UniswapV3Flash localFlashContract = new UniswapV3Flash(address(mockFactory));
        reentrantToken.setTarget(address(localFlashContract));

        vm.expectRevert(ReentrancyGuard.ReentrancyGuard__ReentrantCall.selector);
        localFlashContract.flash(address(reentrantToken), address(0), FEE_MEDIUM, 100, 0);
    }
}

contract FakePool {
    address public token0;
    address public token1;
    uint24 public fee;

    constructor(address _token0, address _token1, uint24 _fee) {
        token0 = _token0;
        token1 = _token1;
        fee = _fee;
    }
}

contract ReentrantFlashToken {
    address public target;
    bool private reentered;

    function setTarget(address _target) external {
        target = _target;
    }

    function transfer(address, uint256) external returns (bool) {
        if (target != address(0) && !reentered) {
            reentered = true;
            UniswapV3Flash(target).flash(address(this), address(0), 3000, 100, 0);
        }
        return true;
    }

    function transferFrom(address, address, uint256) external pure returns (bool) { return true; }
    function balanceOf(address) external pure returns (uint256) { return 1000; }
    function approve(address, uint256) external pure returns (bool) { return true; }
}

contract MockPoolForReentrancy {
    address public token0;
    address public token1;
    uint24 public fee;

    constructor(address _token0, address _token1, uint24 _fee) {
        token0 = _token0;
        token1 = _token1;
        fee = _fee;
    }

    function flash(address _recipient, uint256 /*_amount0*/, uint256 /*_amount1*/, bytes calldata _data) external {
        UniswapV3Flash(_recipient).uniswapV3FlashCallback(10, 10, _data);
    }
}

contract MockFactoryForReentrancy {
    address private pool;

    constructor(address _pool) {
        pool = _pool;
    }

    function getPool(address, address, uint24) external view returns (address) {
        return pool;
    }
}
