# Surena Protocol

**Surena** is a high-performance StableSwap AMM (Automated Market Maker) for EVM-compatible networks. It features a dynamic **Hyper-A mechanism**, **Smart-Fee system**, and oracle-integrated **de-peg protection** — delivering better swap output at lower gas cost than Curve Finance and Uniswap V3.

---

## Benchmark Results (Ethereum Mainnet Fork)

### Gas: `exchange()` — Real Swap with Token Transfers

| Swap Pair | Surena | Curve 3Pool | Improvement |
|-----------|--------|-------------|-------------|
| DAI -> USDC | **94,968** | 132,280 | **28% lower** |
| USDT -> USDC | **106,269** | 145,745 | **27% lower** |

### Gas: `get_dy()` — View Function

| Mode | Surena | Curve 3Pool | Improvement |
|------|--------|-------------|-------------|
| Cold call | **~14,454** | ~47,000 | **69% lower** |
| Warm call | **~12,468** | ~47,000 | **73% lower** |

### Swap Output (USDC received per DAI input)

| Input Amount | Surena | Curve 3Pool | Uniswap V3 | Winner |
|-------------|--------|-------------|------------|--------|
| 100K DAI | 99,989 | 99,959 | 99,968 | **Surena** |
| 1M DAI | 999,899 | 999,581 | 999,676 | **Surena** |
| 10M DAI | 9,998,966 | 9,994,682 | 9,995,017 | **Surena** |

---

## Fuzz Testing Results (10,000+ runs each)

| Test Suite | Tests | Iterations | Status |
|-----------|-------|------------|--------|
| **Dust Attack Protection** | testFuzz_DustAttack | 10,001 | PASS |
| **Depeg + Imbalance Volume** | testFuzz_DepegImbalanceVolume | 10,000 | PASS |
| **High-A Imbalance** | testFuzz_HighA_Imbalance | 10,000 | PASS |
| **Oracle Manipulation** | testFuzz_OracleManipulation | 10,001 | PASS |
| **Near Drain Attack** | testFuzz_NearDrainAttack | 10,000 | PASS |
| **Deep Price Stability** | testFuzz_DeepPriceStability | 10,001 | PASS |
| **Liquidity Imbalance** | testFuzz_LiquidityImbalance | 10,001 | PASS |
| **Trade Size Bounds** | testFuzz_TradeSize_Strict | 10,000 | PASS |
| **Extreme Volume** | testFuzz_ExtremeVolume | 10,000 | PASS |

**Total: 90,004 fuzz iterations with zero failures.**

---

## Architecture

### Three-Token Pool
- **DAI** (18 decimals), **USDC** (6 decimals), **USDT** (6 decimals)
- Chainlink oracle price feeds with staleness checks

### Gas Optimizations
- **Immutable addresses** for tokens and price feeds (zero SLOAD cost)
- **Compile-time constants** for decimal multipliers
- **EIP-1153 transient storage** reentrancy guard (100 gas vs 5,000+ for SSTORE)
- **Packed storage** — `base_A` + `feeReserve` in single 32-byte slot
- **Unrolled Newton-Raphson** loops with optimized initial guess
- **Single-pass oracle caching** — no redundant oracle calls

### Security Features
- **Hyper-A Dynamic Amplification** — adjusts A coefficient based on pool balance ratio
- **Smart Fee** — instant fee ramp-up during de-peg events
- **Oracle Staleness Check** — rejects prices older than 2 hours
- **Price Floor Protection** — rejects manipulated oracle prices
- **Custom Errors** — gas-efficient error handling

---

## Installation & Usage

```bash
# Clone the repository
git clone https://github.com/0xsuren/SurenSwap.git
cd SurenSwap

# Install dependencies
forge install

# Run all tests
forge test -v

# Run fuzz tests with 10,000 iterations
forge test --match-path "test/SurenaAdvancedFuzz.t.sol" --fuzz-runs 10000 -v
forge test --match-path "test/SurenaDeepFuzz.t.sol" --fuzz-runs 10000 -v

# Run mainnet fork comparison (requires MAINNET_RPC_URL in .env)
forge test --match-path "test/SurenaExecutionForkTest.t.sol" --fork-url $MAINNET_RPC_URL -vv
forge test --match-path "test/SurenaComparisonTest.t.sol" --fork-url $MAINNET_RPC_URL -vv
```

---

## Test Suites

| File | Description |
|------|-------------|
| `SurenaExecutionForkTest.t.sol` | Real `exchange()` gas comparison on mainnet fork |
| `SurenaComparisonTest.t.sol` | 3-way output comparison: Surena vs Curve vs UniV3 |
| `SurenaAdvancedFuzz.t.sol` | Security fuzz tests (oracle, depeg, drain attacks) |
| `SurenaDeepFuzz.t.sol` | Deep price stability and liquidity imbalance fuzzing |
| `advancedTestGrok.t.sol` | Advanced scenarios: extreme volume, precision, stale oracle |
| `StableSwapStressTest.t.sol` | Stress benchmarks and sequential stability |
| `SurenaVsCurveStress.t.sol` | Direct Curve comparison under stress |
| `MasterStableSwapTest.t.sol` | Master report with formatted output tables |

---

**Built for the DeFi ecosystem. Surena ensures your liquidity stays stable, even when the market isn't.**
