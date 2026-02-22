# Surena Protocol

**Surena** is a high-performance StableSwap AMM (Automated Market Maker) for EVM-compatible networks. It features a dynamic **Hyper-A mechanism**, **SmartFee system**, and oracle-integrated **de-peg protection** — delivering better swap output at lower gas cost than Curve Finance and Uniswap V3.

---

## Key Innovations

### 1. Hyper-A Dynamic Amplification
Unlike Curve's static `A=4000`, Surena dynamically adjusts `A` based on pool balance ratio:

| Pool State | deviation_ratio | Hyper-A | Behavior |
|-----------|----------------|---------|----------|
| Perfectly balanced | < 10 | `base_A * 15 = 30,000` | Best output, attracts volume |
| Near balanced | < 100 | `base_A * 10 = 20,000` | Very competitive |
| Slightly off | < 500 | `base_A * 5 = 10,000` | Still better than Curve |
| Imbalanced | >= 2000 | `base_A / 2 = 1,000` | LP protection mode |

### 2. SmartFee (Oracle-Aware Dynamic Fee)
Fee scales instantly with oracle price deviation during de-peg events:

| Token Price | Fee | LP Revenue (50%) | Curve Fee |
|------------|-----|------------------|-----------|
| $1.00 (peg) | 0.01% | 0.005% | 0.015% (LP gets $0) |
| $0.99 | 1% | 0.5% | 0.015% (LP gets $0) |
| $0.98 | 3% | 1.5% | 0.015% (LP gets $0) |
| $0.95 | 5% | 2.5% | 0.015% (LP gets $0) |

> **Note:** Curve 3Pool has `admin_fee = 100%` — all swap fees go to veCRV holders, LPs receive $0 in fee revenue. Surena splits fees 50/50 between protocol and LPs.

### 3. Three-Layer LP Protection
1. **SmartFee**: Increases swap cost during de-peg, slowing pool drainage
2. **Hyper-A**: Reduces amplification during imbalance, shifting toward CPMM protection
3. **Oracle Integration**: Real-time Chainlink price feeds detect de-peg instantly

---

## Benchmark Results (Ethereum Mainnet Fork)

### Swap Output: Balanced Pool (50:50)

Surena Hyper-A = 30,000 vs Curve A = 4,000:

| Input Amount (USDT) | Surena (DAI) | Curve 3Pool (DAI) | Uniswap V3 (USDC) | Winner |
|---------------------|-------------|-------------------|-------------------|--------|
| 10K | 9,998 | 9,996 | 9,996 | **Surena** |
| 100K | 99,989 | 99,962 | 99,969 | **Surena** |
| 1M | 999,899 | 999,620 | 999,682 | **Surena** |
| 5M | 4,999,486 | 4,997,920 | 4,998,129 | **Surena** |

### Swap Output: Imbalanced Pool (32:68)

Real Curve 3Pool state (~40M DAI / ~85M USDT). Surena intentionally reduces output to protect LPs:

| Input Amount (USDT) | Surena (DAI) | Curve 3Pool (DAI) | Uniswap V3 (USDC) | Note |
|---------------------|-------------|-------------------|-------------------|------|
| 10K | 9,989 | 9,996 | 9,996 | Protection mode |
| 100K | 99,895 | 99,962 | 99,969 | Protection mode |
| 1M | 998,924 | 999,620 | 999,682 | Protection mode |
| 5M | 4,993,854 | 4,997,920 | 4,998,129 | Protection mode |

> When pool is imbalanced, Surena's Hyper-A enters protection mode (A=1,000) to discourage draining the weak side. This is a feature, not a limitation.

### Gas: `exchange()` (Real Swap with Token Transfers)

| Pool State | Surena | Curve 3Pool | Uniswap V3 | Surena Saving |
|-----------|--------|-------------|------------|--------------|
| Balanced | ~55K | ~118K | ~107K | **53% vs Curve** |
| Imbalanced | ~65K | ~118K | ~107K | **45% vs Curve** |

Surena is the cheapest in **every** scenario.

---

## De-Peg Simulation Results

Simulated USDT de-peg from $1.00 to $0.95 with $42M trading volume:

### LP Drain Protection (10M USDT dumped at $0.95)

| Metric | Surena | Curve 3Pool | UniV3 |
|--------|--------|-------------|-------|
| DAI/USDC drained | Low (SmartFee barrier) | High | Very High |
| LP fee revenue | ~$237K | **$0** | ~$1K |
| Gas per swap | ~66K | ~132K | ~107K |

### Fee Revenue Comparison ($42M volume at $0.95 de-peg)

| Protocol | LP Fee Revenue | Multiplier |
|----------|---------------|------------|
| **Surena** | **$1,050,000** | - |
| UniV3 | $4,200 | Surena earns **250x** more |
| Curve | $0 | Surena earns **infinity** more |

### Progressive De-Peg Timeline

At each price step, 2M USDT is dumped. Surena's SmartFee progressively increases protection:

| Step | Price | SmartFee | LP Fee per Step |
|------|-------|----------|----------------|
| 1 | $1.00 | 0.01% | Minimal |
| 2 | $0.99 | 1% | ~$10K |
| 3 | $0.98 | 3% | ~$30K |
| 4 | $0.97 | 5% | ~$50K |
| 5 | $0.95 | 5% | ~$50K |

---

## Real Swap Replay (815 Curve 3Pool Transactions)

Replayed 815 real DAI/USDC swaps from Curve 3Pool (30-day period, ~$42M volume):

| Metric | Result |
|--------|--------|
| Swaps where Surena output >= Curve | **815/815 (100%)** |
| Average Surena gas | ~65K |
| Average Curve gas | ~132K |
| LP revenue (Surena) | $2,106 |
| LP revenue (Curve) | $0 |

---

## Security Testing

### Fuzz Test Results (130,000+ iterations)

| Test | Fuzz Runs | Status |
|------|-----------|--------|
| Dust Attack Protection | 10,001 | PASS |
| Depeg + Imbalance Volume | 10,000 | PASS |
| High-A Imbalance | 10,000 | PASS |
| Oracle Manipulation | 10,001 | PASS |
| Near Drain Attack | 10,000 | PASS |
| Deep Price Stability | 10,001 | PASS |
| Liquidity Imbalance | 10,001 | PASS |
| Trade Size Bounds | 10,000 | PASS |
| Extreme Volume | 10,000 | PASS |
| Same Token Revert | 10,000 | PASS |
| Sandwich Attack | 10,000 | PASS |
| Consecutive Swaps | 10,000 | PASS |
| Fee Extraction | 10,000 | PASS |
| Balance Manipulation | 10,000 | PASS |
| Rounding Exploit | 10,000 | PASS |
| Precision Loss | 10,000 | PASS |
| Multi-Depeg Stress | 10,000 | PASS |
| Oracle Stale Revert | 10,000 | PASS |
| Swap Symmetry | 10,000 | PASS |

**Total: 19 test suites, 130,000+ fuzz iterations, zero failures.**

---

## Architecture

### Two-Token Pool (Gas-Optimized)
- Optimized for stablecoin pairs (DAI/USDT, DAI/USDC, etc.)
- Chainlink oracle price feeds with 2-hour staleness checks
- 18-decimal and 6-decimal token support via compile-time multipliers

### Gas Optimizations
- **Immutable addresses** for tokens and price feeds (zero SLOAD cost)
- **Compile-time constants** for decimal multipliers (`MULT_0=1`, `MULT_1=1e12`)
- **EIP-1153 transient storage** reentrancy guard (100 gas vs 5,000+ for SSTORE)
- **Packed storage** — `base_A` + `feeReserve` in single 32-byte slot
- **Unrolled Newton-Raphson** loops with optimized initial guess
- **Single-pass oracle caching** — no redundant oracle calls

### Security Features
- **Custom Errors** — gas-efficient error handling (`SmallTrade`, `SameToken`, `SlippageExceeded`, `StalePrice`, `InvalidPrice`)
- **Price Floor Protection** — rejects oracle prices below minimum threshold
- **Reentrancy Guard** — EIP-1153 transient storage based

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

# Run security fuzz tests (10,000 iterations each)
forge test --match-path "test/SurenaSecurityFuzz.t.sol" --fuzz-runs 10000 -v

# Run mainnet fork comparison (requires MAINNET_RPC_URL in .env)
forge test --match-path "test/SurenaDepegSimulation.t.sol" --fork-url $MAINNET_RPC_URL -vv
forge test --match-path "test/SurenaReplayTest.t.sol" --fork-url $MAINNET_RPC_URL -vv
forge test --match-path "test/SurenaComparisonTest.t.sol" --fork-url $MAINNET_RPC_URL -vv
```

---

## Test Suites

| File | Description |
|------|-------------|
| `SurenaDepegSimulation.t.sol` | 6 comprehensive de-peg simulation tests (Surena vs Curve vs UniV3) |
| `SurenaReplayTest.t.sol` | Replay 815 real Curve 3Pool swaps + LP revenue comparison |
| `SurenaSecurityFuzz.t.sol` | 19 security fuzz tests (130K+ iterations) |
| `SurenaComparisonTest.t.sol` | 3-way output comparison: Surena vs Curve vs UniV3 |
| `SurenaExecutionForkTest.t.sol` | Real `exchange()` gas comparison on mainnet fork |
| `SurenaAdvancedFuzz.t.sol` | Advanced fuzz tests (oracle, depeg, drain attacks) |
| `SurenaDeepFuzz.t.sol` | Deep price stability and liquidity imbalance fuzzing |
| `SurenaVsCurveStress.t.sol` | Direct Curve comparison under stress |
| `MasterStableSwapTest.t.sol` | Master report with formatted output tables |
| `StableSwapStressTest.t.sol` | Stress benchmarks and sequential stability |
| `advancedTestGrok.t.sol` | Advanced scenarios: extreme volume, precision, stale oracle |

---

**Built for the DeFi ecosystem. Surena ensures your liquidity stays stable, even when the market isn't.**
