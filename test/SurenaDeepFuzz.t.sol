// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/StableSwapPool.sol";
import "./utils/AddressBook.sol";

contract SurenaDeepFuzz is Test {
    StableSwapPool public surena;
    uint256 constant D18 = 1e18;
    uint256 constant D6 = 1e6;

    function setUp() public {
        surena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.USDT,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            AddressBook.USDT_FEED,
            2000
        );
    }

    /**
     * @dev 1. اصلاح شده: محدود کردن ورودی مستقیم برای جلوگیری از Overflow قبل از Bound
     */
    function testFuzz_DeepPriceStability(uint64 priceInput) public {
        // استفاده از uint64 باعث می‌شود موتور فازینگ اعداد نجومی تولید نکند
        // قیمت را بین 0.1$ (10,000,000) تا 10$ (1,000,000,000) تست می‌کنیم
        uint256 priceUSDC = bound(
            uint256(priceInput),
            10_000_000,
            1_000_000_000
        );

        _mockPrice(AddressBook.USDC_FEED, int256(priceUSDC));
        _mockPrice(AddressBook.DAI_FEED, 100_000_000); // 1$
        _mockPrice(AddressBook.USDT_FEED, 100_000_000); // 1$

        // بالانس‌های سنگین اما در محدوده منطقی (10M , 0.5M, 10M)
        surena.set_balances(10_000_000 * D18, 500_000 * D6, 10_000_000 * D6);

        uint256 dy = surena.get_dy(0, 1, 1000 * D18);
        assertGt(dy, 0, "Output should be positive");
        // بررسی ارزش دلاری: dy * priceUSDC / 1e8 نباید بیش از 120% ورودی ($1000) باشد
        uint256 outputValue = (dy * priceUSDC) / 1e8;
        assertLe(outputValue, 1200 * D6, "Output value exceeded 120% of input");
    }

    /**
     * @dev 2. تست عدم توازن نقدینگی با ورودی‌های کنترل شده
     */
    function testFuzz_LiquidityImbalance(
        uint32 bal0_raw,
        uint32 bal1_raw
    ) public {
        // تبدیل به میلیون دلار برای تست نقدینگی بین 1K تا 100M
        uint256 bal0 = bound(uint256(bal0_raw), 1_000, 100_000_000);
        uint256 bal1 = bound(uint256(bal1_raw), 1_000, 100_000_000);

        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
        _mockPrice(AddressBook.USDT_FEED, 100_000_000);

        surena.set_balances(bal0 * D18, bal1 * D6, 1_000_000 * D6);

        // معامله 100 دلاری
        uint256 dy = surena.get_dy(0, 1, 100 * D18);
        assertGt(dy, 0, "Output should be positive");
        // خروجی نباید از کل موجودی USDC استخر بیشتر بشه
        assertLe(dy, bal1 * D6, "Output exceeded USDC pool balance");
    }

    /**
     * @dev 3. Money Printing Protection (Strict Check)
     */
    function testFuzz_TradeSize_Strict(uint32 amountIn_raw) public {
        // مقدار ورودی بین 1 تا 1 میلیون دلار
        uint256 amountIn = bound(uint256(amountIn_raw), 1, 1_000_000);

        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
        _mockPrice(AddressBook.USDT_FEED, 100_000_000);

        uint256 pb = 50_000_000; // نقدینگی 50 میلیونی
        surena.set_balances(pb * D18, pb * D6, pb * D6);

        uint256 dy = surena.get_dy(0, 1, amountIn * D18);

        // خروجی نباید از ارزش دلاری ورودی (با تلورانس ناچیز برای محاسبات) بیشتر شود
        // چون USDC دسی‌مال 6 دارد، ضرب در 1e6 می‌کنیم
        assertLe(dy, (amountIn * D6) + 10, "Money Printing Detected");
    }

    function _mockPrice(address feed, int256 price) internal {
        vm.mockCall(
            feed,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(
                uint80(1),
                price,
                block.timestamp,
                block.timestamp,
                uint80(1)
            )
        );
    }
}
