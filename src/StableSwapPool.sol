//$ forge test --match-path test/SurenaComparisonTest.t.sol --fork-url $MAINNET_RPC_URL -vv

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IPriceOracle {
    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80);
}

contract StableSwapPool is ERC20, Ownable {
    using SafeERC20 for IERC20;

    // ── Custom errors (cheaper than string reverts) ──
    error SmallTrade();
    error SlippageExceeded();
    error StalePrice();
    error InvalidPrice();

    // ── Immutable addresses — stored in bytecode, zero SLOAD cost ──
    address private immutable _token0;
    address private immutable _token1;
    address private immutable _token2;
    address private immutable _priceFeed0;
    address private immutable _priceFeed1;
    address private immutable _priceFeed2;

    // ── Storage ──
    uint256[3] public balances;

    // Packed into single storage slot
    uint128 public feeReserve;
    uint128 public base_A;

    // ── Constants ──
    uint256 private constant MULT_0 = 1;
    uint256 private constant MULT_1 = 1e12;
    uint256 private constant MULT_2 = 1e12;

    uint256 private constant N_COINS = 3;
    uint256 private constant FEE_DENOMINATOR = 10000;
    uint256 private constant ADMIN_FEE_RATIO = 5000;
    uint256 private constant ORACLE_STALE_THRESHOLD = 2 hours;
    uint256 private constant MIN_TRADE_SIZE = 1e6;

    event TokenExchange(
        address indexed buyer,
        uint256 sold_id,
        uint256 tokens_sold,
        uint256 bought_id,
        uint256 tokens_bought
    );

    // ── Transient storage reentrancy guard (EIP-1153) ──
    modifier nonReentrant() {
        assembly ("memory-safe") {
            if tload(0) { revert(0, 0) }
            tstore(0, 1)
        }
        _;
        assembly ("memory-safe") {
            tstore(0, 0)
        }
    }

    constructor(
        address _t0,
        address _t1,
        address _t2,
        address _f0,
        address _f1,
        address _f2,
        uint256 _A
    ) ERC20("Surena LP Token", "SLP") Ownable(msg.sender) {
        _token0 = _t0;
        _token1 = _t1;
        _token2 = _t2;
        _priceFeed0 = _f0;
        _priceFeed1 = _f1;
        _priceFeed2 = _f2;
        base_A = uint128(_A);
    }

    // ── Compatibility getters (same ABI as original public arrays) ──

    function tokens(uint256 idx) external view returns (address) {
        return _getToken(idx);
    }

    function priceFeeds(uint256 idx) external view returns (address) {
        return _getPriceFeed(idx);
    }

    function multipliers(uint256 idx) external pure returns (uint256) {
        return _getMult(idx);
    }

    // ── Internal helpers ──

    function _getToken(uint256 idx) internal view returns (address) {
        if (idx == 0) return _token0;
        if (idx == 1) return _token1;
        return _token2;
    }

    function _getPriceFeed(uint256 idx) internal view returns (address) {
        if (idx == 0) return _priceFeed0;
        if (idx == 1) return _priceFeed1;
        return _priceFeed2;
    }

    function _getMult(uint256 idx) internal pure returns (uint256) {
        if (idx == 0) return MULT_0;
        if (idx == 1) return MULT_1;
        return MULT_2;
    }

    // Fetch price from a specific feed (inline oracle call, no index lookup)
    function _fetchPrice(address feed) internal view returns (uint256) {
        (, int256 answer, , uint256 updatedAt, ) = IPriceOracle(feed).latestRoundData();
        if (block.timestamp - updatedAt >= ORACLE_STALE_THRESHOLD) revert StalePrice();
        if (answer <= 1000) revert InvalidPrice();
        return uint256(answer);
    }

    // Single-pass: fetch xp + prices using immutable feed addresses directly
    function _getXPWithPrices() internal view returns (
        uint256[3] memory xp,
        uint256[3] memory prices
    ) {
        prices[0] = _fetchPrice(_priceFeed0);
        prices[1] = _fetchPrice(_priceFeed1);
        prices[2] = _fetchPrice(_priceFeed2);

        xp[0] = (balances[0] * prices[0]) / 1e8;                   // MULT_0 = 1
        xp[1] = (balances[1] * MULT_1 * prices[1]) / 1e8;
        xp[2] = (balances[2] * MULT_2 * prices[2]) / 1e8;
    }

    // Hyper-A with unrolled loop + ultra-balanced tier
    function _get_hyper_A(
        uint256[3] memory xp
    ) internal view returns (uint256) {
        uint256 S = xp[0] + xp[1] + xp[2];
        if (S == 0) return base_A;

        uint256 min_xp = xp[0];
        if (xp[1] < min_xp) min_xp = xp[1];
        if (xp[2] < min_xp) min_xp = xp[2];

        uint256 deviation_ratio = ((S - N_COINS * min_xp) * 10000) / S;

        uint256 _base_A = base_A;

        if (deviation_ratio < 10) return _base_A * 15;
        if (deviation_ratio < 100) return _base_A * 10;
        if (deviation_ratio < 500) return _base_A * 5;
        if (deviation_ratio > 2000) return _base_A / 2;

        return _base_A * (10 - deviation_ratio / 200);
    }

    function _getSmartFee(uint256 price_i, uint256 price_j) internal pure returns (uint256) {
        uint256 dev_i = price_i < 1e8 ? 1e8 - price_i : 0;
        uint256 dev_j = price_j < 1e8 ? 1e8 - price_j : 0;
        uint256 maxDev = dev_i > dev_j ? dev_i : dev_j;

        if (maxDev >= 5_000_000) return 500;
        if (maxDev >= 2_000_000) return 300;
        if (maxDev >= 1_000_000) return 100;
        return 1;
    }

    // Newton-Raphson for D — unrolled inner loop
    function get_D(
        uint256[3] memory _xp,
        uint256 _A
    ) public pure returns (uint256) {
        uint256 S = _xp[0] + _xp[1] + _xp[2];
        if (S == 0) return 0;
        uint256 D = S;
        uint256 Ann = _A * N_COINS;
        for (uint256 iter; iter < 255; ) {
            uint256 D_P = D;
            D_P = (D_P * D) / (_xp[0] * 3 + 1);
            D_P = (D_P * D) / (_xp[1] * 3 + 1);
            D_P = (D_P * D) / (_xp[2] * 3 + 1);
            uint256 prev_D = D;
            D = ((Ann * S + D_P * 3) * D) / ((Ann - 1) * D + 4 * D_P);
            if (D > prev_D ? D - prev_D <= 1 : prev_D - D <= 1) break;
            unchecked { iter++; }
        }
        return D;
    }

    function get_dy(
        uint256 i,
        uint256 j,
        uint256 dx
    ) public view returns (uint256) {
        if (dx < MIN_TRADE_SIZE) revert SmallTrade();

        (uint256[3] memory xp, uint256[3] memory prices) = _getXPWithPrices();
        uint256 hyper_A = _get_hyper_A(xp);
        uint256 D = get_D(xp, hyper_A);

        uint256 mult_i = _getMult(i);
        uint256 x = xp[i] + (dx * mult_i * prices[i]) / 1e8;
        uint256 y = _get_y(i, j, x, xp, D, hyper_A);
        uint256 dy_xp = xp[j] - y - 1;

        uint256 fee = _getSmartFee(prices[i], prices[j]);
        uint256 dy_fee = (dy_xp * fee) / FEE_DENOMINATOR;

        return ((dy_xp - dy_fee) * 1e8) / (_getMult(j) * prices[j]);
    }

    function exchange(
        uint256 i,
        uint256 j,
        uint256 dx,
        uint256 min_dy
    ) external nonReentrant returns (uint256) {
        if (dx < MIN_TRADE_SIZE) revert SmallTrade();

        (uint256[3] memory xp, uint256[3] memory prices) = _getXPWithPrices();
        uint256 hyper_A = _get_hyper_A(xp);
        uint256 D = get_D(xp, hyper_A);

        uint256 mult_i = _getMult(i);
        uint256 mult_j = _getMult(j);
        uint256 x = xp[i] + (dx * mult_i * prices[i]) / 1e8;
        uint256 y = _get_y(i, j, x, xp, D, hyper_A);
        uint256 dy_xp = xp[j] - y - 1;

        uint256 fee = _getSmartFee(prices[i], prices[j]);
        uint256 dy_fee = (dy_xp * fee) / FEE_DENOMINATOR;

        uint256 dy = ((dy_xp - dy_fee) * 1e8) / (mult_j * prices[j]);
        if (dy < min_dy) revert SlippageExceeded();

        IERC20(_getToken(i)).safeTransferFrom(msg.sender, address(this), dx);
        IERC20(_getToken(j)).safeTransfer(msg.sender, dy);
        balances[i] += dx;
        balances[j] -= dy;

        uint256 admin_fee = (dy_fee * ADMIN_FEE_RATIO) / FEE_DENOMINATOR;
        feeReserve += uint128(admin_fee);

        emit TokenExchange(msg.sender, i, dx, j, dy);
        return dy;
    }

    // Newton-Raphson for y — better initial guess
    function _get_y(
        uint256 i,
        uint256 j,
        uint256 x,
        uint256[3] memory _xp,
        uint256 D,
        uint256 _A
    ) internal pure returns (uint256) {
        uint256 Ann = _A * N_COINS;
        uint256 c = D;
        uint256 S;
        uint256 _x;
        for (uint256 k; k < N_COINS; ) {
            if (k == i) _x = x;
            else if (k != j) _x = _xp[k];
            else {
                unchecked { k++; }
                continue;
            }
            S += _x;
            c = (c * D) / (_x * N_COINS);
            unchecked { k++; }
        }
        c = (c * D) / (Ann * N_COINS);
        uint256 b = S + D / Ann;

        uint256 y = _xp[j] < D ? _xp[j] : D;

        for (uint256 k; k < 255; ) {
            uint256 prev_y = y;
            y = (y * y + c) / (2 * y + b - D);
            if (y > prev_y ? y - prev_y <= 1 : prev_y - y <= 1) break;
            unchecked { k++; }
        }
        return y;
    }

    function getPrice(uint256 i) public view returns (uint256) {
        return _fetchPrice(_getPriceFeed(i));
    }

    function set_balances(
        uint256 b1,
        uint256 b2,
        uint256 b3
    ) external onlyOwner {
        balances = [b1, b2, b3];
    }
}
