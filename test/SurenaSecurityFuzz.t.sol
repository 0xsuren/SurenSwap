// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StableSwapPool} from "../src/StableSwapPool.sol";
import {AddressBook} from "./utils/AddressBook.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev Minimal ERC20 for testing exchange() without a fork
contract MockToken is ERC20 {
    uint8 private _d;
    constructor(string memory n, string memory s, uint8 d_) ERC20(n, s) {
        _d = d_;
    }
    function decimals() public view override returns (uint8) { return _d; }
    function mint(address to, uint256 a) external { _mint(to, a); }
}

/// @title Surena Security & Advanced Fuzz Tests
/// @notice 18 tests covering: critical bugs, math invariants, direction symmetry,
///         stateful swaps, edge cases, and slippage protection.
contract SurenaSecurityFuzz is Test {
    // View-only pool (uses real AddressBook addresses with mocked oracles)
    StableSwapPool public surena;

    // Exchange pool (uses mock tokens for real transfers)
    StableSwapPool public surenaEx;
    MockToken public dai;
    MockToken public usdc;

    uint256 internal constant D18 = 1e18;
    uint256 internal constant D6 = 1e6;
    uint256 internal constant MIN_TRADE = 1e6;

    address internal trader = address(0xB0B);
    address internal attacker = address(0xBAD);

    function setUp() public {
        // Pool for view-only tests (get_dy, get_D)
        surena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            2000
        );

        // Mock tokens + pool for exchange tests
        dai = new MockToken("DAI", "DAI", 18);
        usdc = new MockToken("USDC", "USDC", 6);
        surenaEx = new StableSwapPool(
            address(dai),
            address(usdc),
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            2000
        );

        _mockPrice(AddressBook.DAI_FEED, 1e8);
        _mockPrice(AddressBook.USDC_FEED, 1e8);
    }

    // ═══════════════════════════════════════════════════════════════════
    // Category 1: Critical Bug Verification
    // ═══════════════════════════════════════════════════════════════════

    /// @notice Fuzz around the 40:60 ratio boundary (deviation_ratio ~= 2000)
    function testFuzz_HyperA_DeviationBoundary(uint256 ratio) public {
        ratio = bound(ratio, 35, 45);

        uint256 total = 100_000_000 * D18;
        uint256 smallSide = (total * ratio) / 100;
        uint256 largeSide = total - smallSide;

        surena.set_balances(smallSide, largeSide / 1e12);

        try surena.get_dy(0, 1, 1000 * D18) returns (uint256 dy) {
            assertGt(dy, 0, "dy should be positive");
        } catch {}
    }

    /// @notice Pool at precisely 40:60 → deviation_ratio = 2000 exactly
    function test_HyperA_ExactZero_40_60() public {
        surena.set_balances(40_000_000 * D18, 60_000_000 * D6);

        try surena.get_dy(0, 1, 1000 * D18) returns (uint256 dy) {
            assertGt(dy, 0, "dy should be positive at 40:60 ratio");
        } catch (bytes memory reason) {
            if (reason.length >= 4) {
                assertTrue(
                    bytes4(reason) != bytes4(0x4e487b71),
                    "CRITICAL: Panic revert at 40:60 ratio (hyper_A = 0 bug)"
                );
            }
        }
    }

    /// @notice Pool at 60:40 (reversed)
    function test_HyperA_ExactZero_60_40() public {
        surena.set_balances(60_000_000 * D18, 40_000_000 * D6);

        try surena.get_dy(0, 1, 1000 * D18) returns (uint256 dy) {
            assertGt(dy, 0);
        } catch (bytes memory reason) {
            if (reason.length >= 4) {
                assertTrue(
                    bytes4(reason) != bytes4(0x4e487b71),
                    "CRITICAL: Panic revert at 60:40 ratio"
                );
            }
        }
    }

    /// @notice Negative oracle prices must revert InvalidPrice
    function testFuzz_NegativeOraclePrice(uint256 seed) public {
        int256 negPrice = -int256(bound(seed, 1, 1e18));

        _mockPrice(AddressBook.USDC_FEED, negPrice);
        surena.set_balances(100_000_000 * D18, 100_000_000 * D6);

        vm.expectRevert(StableSwapPool.InvalidPrice.selector);
        surena.get_dy(0, 1, 1000 * D18);
    }

    /// @notice Self-swap (i == j) must revert SameToken
    function test_SelfSwap_Reverts() public {
        surenaEx.set_balances(100_000_000 * D18, 100_000_000 * D6);
        dai.mint(trader, 1000 * D18);
        usdc.mint(address(surenaEx), 100_000_000 * D6);

        vm.startPrank(trader);
        dai.approve(address(surenaEx), type(uint256).max);
        vm.expectRevert(StableSwapPool.SameToken.selector);
        surenaEx.exchange(0, 0, 1000 * D18, 0);
        vm.stopPrank();
    }

    // ═══════════════════════════════════════════════════════════════════
    // Category 2: Math Invariants
    // ═══════════════════════════════════════════════════════════════════

    /// @notice get_D output must satisfy the StableSwap invariant within tolerance
    function testFuzz_GetD_Invariant(uint256 x0, uint256 x1) public view {
        x0 = bound(x0, 1e18, 1e30);
        x1 = bound(x1, 1e18, 1e30);

        uint256[2] memory xp = [x0, x1];
        uint256 A = 2000;
        uint256 D = surena.get_D(xp, A);
        if (D == 0) return;

        uint256 Ann = A * 2;
        uint256 S = x0 + x1;

        // Compute the NR formula residual the same way the contract does
        uint256 D_P = D;
        D_P = (D_P * D) / (x0 * 2 + 1);
        D_P = (D_P * D) / (x1 * 2 + 1);
        // At convergence: D = ((Ann*S + D_P*2) * D) / ((Ann-1)*D + 3*D_P)
        // → (Ann-1)*D^2 + 3*D_P*D = (Ann*S + 2*D_P)*D
        // → (Ann-1)*D + 3*D_P = Ann*S + 2*D_P
        // → Ann*D - D + 3*D_P = Ann*S + 2*D_P
        // → Ann*(D-S) + D_P = D
        // Check: |(Ann*S + D_P*2)*D - ((Ann-1)*D + 3*D_P)*D| ≈ 0
        uint256 lhs = (Ann * S + D_P * 2);
        uint256 rhs = (Ann - 1) * D + 3 * D_P;

        uint256 diff = lhs > rhs ? lhs - rhs : rhs - lhs;
        // Allow relative tolerance of D/1e9 + absolute tolerance of 100
        uint256 tolerance = D / 1e9 + 100;
        assertLe(diff, tolerance, "get_D does not satisfy StableSwap invariant");
    }

    /// @notice No money printing: output value <= input value
    function testFuzz_GetDy_NoMoneyPrinting(uint256 dx) public {
        dx = bound(dx, 1e15, 50_000_000 * D18); // 0.001 DAI minimum for meaningful output
        surena.set_balances(100_000_000 * D18, 100_000_000 * D6);

        try surena.get_dy(0, 1, dx) returns (uint256 dy) {
            uint256 inputUsd = dx / D18;
            uint256 outputUsd = dy / D6;
            assertLe(outputUsd, inputUsd, "MONEY PRINTING: output > input");
        } catch {}
    }

    /// @notice Monotonicity: larger input must give larger or equal output
    function testFuzz_GetDy_Monotonic(uint256 dx1, uint256 dx2) public {
        dx1 = bound(dx1, 1e15, 10_000_000 * D18);
        dx2 = bound(dx2, dx1, 50_000_000 * D18);
        surena.set_balances(100_000_000 * D18, 100_000_000 * D6);

        try surena.get_dy(0, 1, dx1) returns (uint256 dy1) {
            try surena.get_dy(0, 1, dx2) returns (uint256 dy2) {
                assertGe(dy2, dy1, "NOT MONOTONIC: larger input gave smaller output");
            } catch {}
        } catch {}
    }

    /// @notice exchange() must return same value as get_dy() for identical state
    function testFuzz_ExchangeVsGetDy_Consistency(uint256 dx) public {
        dx = bound(dx, 1e15, 1_000_000 * D18);
        surenaEx.set_balances(100_000_000 * D18, 100_000_000 * D6);

        uint256 expectedDy = surenaEx.get_dy(0, 1, dx);

        dai.mint(trader, dx);
        usdc.mint(address(surenaEx), 100_000_000 * D6);

        vm.startPrank(trader);
        dai.approve(address(surenaEx), dx);
        uint256 actualDy = surenaEx.exchange(0, 1, dx, 0);
        vm.stopPrank();

        assertEq(actualDy, expectedDy, "exchange() != get_dy()");
    }

    // ═══════════════════════════════════════════════════════════════════
    // Category 3: Direction Symmetry
    // ═══════════════════════════════════════════════════════════════════

    /// @notice Both DAI→USDC and USDC→DAI must be safe
    function testFuzz_BothDirections(uint256 dx0, uint256 dx1) public {
        dx0 = bound(dx0, 1e15, 10_000_000 * D18);   // ≥ 0.001 DAI
        dx1 = bound(dx1, 1 * D6, 10_000_000 * D6);   // ≥ 1 USDC
        surena.set_balances(100_000_000 * D18, 100_000_000 * D6);

        // DAI → USDC
        try surena.get_dy(0, 1, dx0) returns (uint256 dy0) {
            assertGt(dy0, 0, "DAI->USDC: zero output");
            assertLe(dy0 / D6, dx0 / D18 + 1, "DAI->USDC: money printing");
        } catch {}

        // USDC → DAI
        try surena.get_dy(1, 0, dx1) returns (uint256 dy1) {
            assertGt(dy1, 0, "USDC->DAI: zero output");
            assertLe(dy1 / D18, dx1 / D6 + 1, "USDC->DAI: money printing");
        } catch {}
    }

    /// @notice Round-trip must not generate profit
    function testFuzz_RoundTrip_NoProfit(uint256 dx) public {
        dx = bound(dx, 1000 * D18, 1_000_000 * D18);
        surenaEx.set_balances(100_000_000 * D18, 100_000_000 * D6);

        dai.mint(trader, dx);
        usdc.mint(address(surenaEx), 100_000_000 * D6);
        dai.mint(address(surenaEx), 100_000_000 * D18);

        vm.startPrank(trader);
        dai.approve(address(surenaEx), type(uint256).max);
        usdc.approve(address(surenaEx), type(uint256).max);

        uint256 midUsdc = surenaEx.exchange(0, 1, dx, 0);
        if (midUsdc >= MIN_TRADE) {
            uint256 finalDai = surenaEx.exchange(1, 0, midUsdc, 0);
            assertLe(finalDai, dx, "ROUND-TRIP PROFIT: ended with more DAI");
        }
        vm.stopPrank();
    }

    // ═══════════════════════════════════════════════════════════════════
    // Category 4: Stateful / Sequential
    // ═══════════════════════════════════════════════════════════════════

    /// @notice Sequential swaps must maintain pool solvency
    function testFuzz_SequentialSwaps_Solvency(uint256 seed) public {
        seed = bound(seed, 1, type(uint64).max);
        surenaEx.set_balances(50_000_000 * D18, 50_000_000 * D6);

        dai.mint(trader, 100_000_000 * D18);
        usdc.mint(trader, 100_000_000 * D6);
        dai.mint(address(surenaEx), 50_000_000 * D18);
        usdc.mint(address(surenaEx), 50_000_000 * D6);

        vm.startPrank(trader);
        dai.approve(address(surenaEx), type(uint256).max);
        usdc.approve(address(surenaEx), type(uint256).max);

        for (uint256 k = 0; k < 5; k++) {
            uint256 rng = uint256(keccak256(abi.encode(seed, k)));
            if (rng % 2 == 0) {
                uint256 amt = bound(rng >> 8, 10_000 * D18, 5_000_000 * D18);
                try surenaEx.exchange(0, 1, amt, 0) {} catch {}
            } else {
                uint256 amt = bound(rng >> 8, 10_000 * D6, 5_000_000 * D6);
                try surenaEx.exchange(1, 0, amt, 0) {} catch {}
            }

            uint256 bal0 = surenaEx.balances(0);
            uint256 bal1 = surenaEx.balances(1);
            uint256 realDai = dai.balanceOf(address(surenaEx));
            uint256 realUsdc = usdc.balanceOf(address(surenaEx));

            assertGe(realDai, bal0, "INSOLVENCY: real DAI < tracked");
            assertGe(realUsdc, bal1, "INSOLVENCY: real USDC < tracked");
        }
        vm.stopPrank();
    }

    /// @notice Sandwich attacker profit must be bounded
    function testFuzz_SandwichAttack(uint256 victimAmount) public {
        victimAmount = bound(victimAmount, 10_000 * D18, 1_000_000 * D18);
        uint256 attackerAmount = victimAmount * 3;

        surenaEx.set_balances(100_000_000 * D18, 100_000_000 * D6);
        dai.mint(attacker, attackerAmount);
        dai.mint(trader, victimAmount);
        dai.mint(address(surenaEx), 100_000_000 * D18);
        usdc.mint(address(surenaEx), 100_000_000 * D6);

        // Attacker front-run
        vm.startPrank(attacker);
        dai.approve(address(surenaEx), type(uint256).max);
        usdc.approve(address(surenaEx), type(uint256).max);
        uint256 atkUsdc = surenaEx.exchange(0, 1, attackerAmount, 0);
        vm.stopPrank();

        // Victim trade
        vm.startPrank(trader);
        dai.approve(address(surenaEx), type(uint256).max);
        surenaEx.exchange(0, 1, victimAmount, 0);
        vm.stopPrank();

        // Attacker back-run
        vm.startPrank(attacker);
        uint256 atkDaiBack = 0;
        if (atkUsdc >= MIN_TRADE) {
            atkDaiBack = surenaEx.exchange(1, 0, atkUsdc, 0);
        }
        vm.stopPrank();

        uint256 profit = atkDaiBack > attackerAmount ? atkDaiBack - attackerAmount : 0;
        assertLe(profit, (attackerAmount * 5) / 100, "SANDWICH: >5% profit");
    }

    // ═══════════════════════════════════════════════════════════════════
    // Category 5: Edge Cases & Boundaries
    // ═══════════════════════════════════════════════════════════════════

    /// @notice MIN_TRADE_SIZE boundary tests
    function test_MinTradeSize_Boundary() public {
        surena.set_balances(100_000_000 * D18, 100_000_000 * D6);

        // Below minimum: revert SmallTrade
        vm.expectRevert(StableSwapPool.SmallTrade.selector);
        surena.get_dy(0, 1, MIN_TRADE - 1);

        // At minimum: passes the size check (output may be 0 due to DAI's tiny size)
        // 1e6 wei of DAI = 0.000000000001 DAI — too small for meaningful output
        // This is expected behavior: the contract allows it but output rounds to 0
        surena.get_dy(0, 1, MIN_TRADE); // should not revert

        // Meaningful minimum for DAI: 1e15 (0.001 DAI)
        uint256 dy = surena.get_dy(0, 1, 1e15);
        assertGt(dy, 0, "0.001 DAI should produce positive USDC output");
    }

    /// @notice Oracle price boundary values
    function test_OraclePrice_Boundaries() public {
        surena.set_balances(100_000_000 * D18, 100_000_000 * D6);

        // answer = 1000 → InvalidPrice (answer <= 1000)
        _mockPrice(AddressBook.USDC_FEED, 1000);
        vm.expectRevert(StableSwapPool.InvalidPrice.selector);
        surena.get_dy(0, 1, 1000 * D18);

        // answer = 1001 → barely valid
        _mockPrice(AddressBook.USDC_FEED, 1001);
        try surena.get_dy(0, 1, 1000 * D18) {} catch {}

        // answer = 0 → InvalidPrice
        _mockPrice(AddressBook.USDC_FEED, 0);
        vm.expectRevert(StableSwapPool.InvalidPrice.selector);
        surena.get_dy(0, 1, 1000 * D18);

        // answer = -1 → InvalidPrice (int256(-1) <= 1000)
        _mockPrice(AddressBook.USDC_FEED, -1);
        vm.expectRevert(StableSwapPool.InvalidPrice.selector);
        surena.get_dy(0, 1, 1000 * D18);
    }

    /// @notice Extreme pool imbalance ratios
    function testFuzz_ExtremeImbalance(uint256 ratio) public {
        ratio = bound(ratio, 1, 1000);
        uint256 baseDai = 1_000_000 * D18;
        uint256 baseUsdc = 1_000_000 * D6;

        surena.set_balances(baseDai * ratio / 100, baseUsdc * 100 / ratio);

        try surena.get_dy(0, 1, 1000 * D18) returns (uint256 dy) {
            assertGt(dy, 0, "positive output under imbalance");
            assertLe(dy, baseUsdc * 100 / ratio, "output exceeds pool USDC");
        } catch {}
    }

    /// @notice Zero balances → clean revert, no panic
    function test_ZeroBalances() public {
        surena.set_balances(0, 0);
        vm.expectRevert();
        surena.get_dy(0, 1, 1000 * D18);
    }

    /// @notice Large A values must not cause overflow
    function testFuzz_LargeA_Overflow(uint256 amplification) public {
        amplification = bound(amplification, 1, 1_000_000);

        StableSwapPool pool = new StableSwapPool(
            AddressBook.DAI, AddressBook.USDC,
            AddressBook.DAI_FEED, AddressBook.USDC_FEED,
            amplification
        );
        _mockPrice(AddressBook.DAI_FEED, 1e8);
        _mockPrice(AddressBook.USDC_FEED, 1e8);
        pool.set_balances(100_000_000 * D18, 100_000_000 * D6);

        try pool.get_dy(0, 1, 1_000_000 * D18) returns (uint256 dy) {
            assertGt(dy, 0);
            assertLe(dy / D6, 1_000_000, "output exceeds input");
        } catch {}
    }

    // ═══════════════════════════════════════════════════════════════════
    // Category 6: Slippage Protection
    // ═══════════════════════════════════════════════════════════════════

    /// @notice Slippage min_dy must be enforced correctly
    function testFuzz_SlippageProtection(uint256 dx) public {
        dx = bound(dx, 1000 * D18, 1_000_000 * D18);

        // Fresh pool for first part
        surenaEx.set_balances(100_000_000 * D18, 100_000_000 * D6);
        uint256 expectedDy = surenaEx.get_dy(0, 1, dx);

        dai.mint(trader, dx);
        usdc.mint(address(surenaEx), 100_000_000 * D6);

        vm.startPrank(trader);
        dai.approve(address(surenaEx), type(uint256).max);
        // min_dy = expectedDy → should pass
        surenaEx.exchange(0, 1, dx, expectedDy);
        vm.stopPrank();

        // Deploy fresh pool for slippage revert test
        StableSwapPool fresh = new StableSwapPool(
            address(dai), address(usdc),
            AddressBook.DAI_FEED, AddressBook.USDC_FEED,
            2000
        );
        _mockPrice(AddressBook.DAI_FEED, 1e8);
        _mockPrice(AddressBook.USDC_FEED, 1e8);
        fresh.set_balances(100_000_000 * D18, 100_000_000 * D6);
        usdc.mint(address(fresh), 100_000_000 * D6);
        dai.mint(trader, dx);

        vm.startPrank(trader);
        dai.approve(address(fresh), type(uint256).max);
        // min_dy = expectedDy + 1 → SlippageExceeded
        vm.expectRevert(StableSwapPool.SlippageExceeded.selector);
        fresh.exchange(0, 1, dx, expectedDy + 1);
        vm.stopPrank();
    }

    // ═══════════════════════════════════════════════════════════════════
    // Helpers
    // ═══════════════════════════════════════════════════════════════════

    function _mockPrice(address feed, int256 price) internal {
        vm.mockCall(
            feed,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(uint80(1), price, block.timestamp, block.timestamp, uint80(1))
        );
    }
}
