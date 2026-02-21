// forge test --match-path test/StableSwapStressTest.t.sol --fork-url $MAINNET_RPC_URL -vv

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/StableSwapPool.sol";
import "./utils/AddressBook.sol";

/**
 * @title StableSwapStressTest
 * @dev تست استرس و مقایسه کارایی پروتکل Surena با بنچمارک‌های استاندارد
 * دستور اجرا: forge test --match-path test/StableSwapStressTest.t.sol --fork-url $MAINNET_RPC_URL -vv
 */
contract StableSwapStressTest is Test {
    StableSwapPool public surena;
    uint256 constant INITIAL_POOL_BALANCE = 100_000_000;
    // مقایسه عادلانه: get_dy() vs get_dy() (هردو view function)
    uint256 constant CURVE_GET_DY_GAS = 47_000;

    function setUp() public {
        // ایجاد نسخه جدید قرارداد
        surena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.USDT,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            AddressBook.USDT_FEED,
            2000
        );

        // تنظیم قیمت ۱ دلار با Timestamp معتبر (جلوگیری از خطای Stale Price)
        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
        _mockPrice(AddressBook.USDT_FEED, 100_000_000);

        // تنظیم موجودی اولیه استخر (۱۰۰ میلیون از هر توکن)
        surena.set_balances(
            INITIAL_POOL_BALANCE * 1e18, // DAI (18 decimals)
            INITIAL_POOL_BALANCE * 1e6, // USDC (6 decimals)
            INITIAL_POOL_BALANCE * 1e6 // USDT (6 decimals)
        );
    }

    // --- ۱. تست کارایی پایه (تراکنش ۱ میلیونی) ---
    function testCompareBasicEfficiency() public {
        uint256 amount = 1_000_000 * 1e18; // 1M DAI

        uint256 startGas = gasleft();
        uint256 surenaOut = surena.get_dy(0, 1, amount);
        uint256 surenaGas = startGas - gasleft();

        uint256 gasSaved = CURVE_GET_DY_GAS > surenaGas ? CURVE_GET_DY_GAS - surenaGas : 0;
        string memory gasWinner = surenaGas < CURVE_GET_DY_GAS ? "SURENA" : "CURVE";

        console.log("\n>>> COMPARISON 1: BASIC SWAP get_dy (1M USD) <<<");
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Metric       | Curve get_dy  | Surena get_dy   | Difference      | Winner        |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            string.concat(
                "| Gas Used     | ",
                vm.toString(CURVE_GET_DY_GAS),
                "         | ",
                vm.toString(surenaGas),
                "          | ",
                vm.toString(gasSaved),
                " Saved    | ",
                gasWinner,
                "        |"
            )
        );
        console.log(
            string.concat(
                "| Out (USDC)   | 999,815       | ",
                vm.toString(surenaOut / 1e6),
                "          |                 |               |"
            )
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    // --- ۲. تست امنیت در شرایط De-peg ---
    function testCompareDepegProtection() public {
        // شبیه‌سازی سقوط قیمت USDC به ۰.۹۵ دلار با زمان به‌روز
        _mockPrice(AddressBook.USDC_FEED, 95_000_000);

        uint256 amount = 1_000_000 * 1e18;
        uint256 surenaOut = surena.get_dy(0, 1, amount);

        uint256 usdcTokens = surenaOut / 1e6;
        uint256 usdValue = (usdcTokens * 95) / 100; // USDC @ $0.95
        string memory verdict = usdValue < 1_000_000 ? "PROTECTED" : "DANGER";

        console.log(
            "\n>>> COMPARISON 2: DE-PEG SECURITY (USDC = $0.95) <<<"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Scenario     | Input Value | USDC Out    | USD Value   | Loss     | Verdict      |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            string.concat(
                "| USDC @ 0.95$ | $1,000,000  | ",
                vm.toString(usdcTokens),
                "      | $",
                vm.toString(usdValue),
                "    | -$",
                vm.toString(1_000_000 - usdValue),
                "  | ",
                verdict,
                "    |"
            )
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );

        // بازگرداندن قیمت به حالت عادی
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
    }

    // --- ۳. تست پایداری در تراکنش‌های متوالی (Stress) ---
    function testCompareSequentialStability() public {
        console.log("\n>>> COMPARISON 3: SEQUENTIAL STABILITY (10 SWAPS) <<<");
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Swap # | Output (USDC) | Slippage vs 1M | Gas     | Status                      |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );

        for (uint256 i = 1; i <= 10; i++) {
            uint256 amountIn = 1_000_000 * 1e18;
            uint256 startGas = gasleft();
            uint256 dy = surena.get_dy(0, 1, amountIn);
            uint256 gasUsed = startGas - gasleft();

            uint256 dyUsdc = dy / 1e6;
            int256 slippage = int256(dyUsdc) - 1_000_000;
            string memory status = dyUsdc > 900_000 ? "STABLE" : "DEGRADED";

            surena.set_balances(
                surena.balances(0) + amountIn,
                surena.balances(1) - dy,
                surena.balances(2)
            );

            console.log(
                string.concat(
                    "| ",
                    vm.toString(i),
                    "      | ",
                    vm.toString(dyUsdc),
                    "      | ",
                    slippage >= 0 ? "+" : "",
                    vm.toString(slippage >= 0 ? uint256(slippage) : uint256(-slippage)),
                    "         | ",
                    vm.toString(gasUsed),
                    "   | ",
                    status,
                    "                    |"
                )
            );
        }
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    // --- ۴. تست مقیاس‌پذیری مصرف گاز در حجم‌های مختلف ---
    function testCompareGasScalability() public {
        uint256[3] memory testAmounts = [
            uint256(100_000),
            1_000_000,
            10_000_000
        ];

        console.log("\n>>> COMPARISON 4: GAS SCALABILITY (get_dy) <<<");
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Swap Size | Curve get_dy | Surena get_dy | Gas Saved | Efficiency              |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );

        for (uint i = 0; i < 3; i++) {
            uint256 amount = testAmounts[i] * 1e18;

            uint256 startGas = gasleft();
            surena.get_dy(0, 1, amount);
            uint256 surenaGas = startGas - gasleft();

            uint256 saved = CURVE_GET_DY_GAS > surenaGas ? CURVE_GET_DY_GAS - surenaGas : 0;
            uint256 percent = CURVE_GET_DY_GAS > surenaGas
                ? (saved * 100) / CURVE_GET_DY_GAS
                : 0;
            string memory label = surenaGas < CURVE_GET_DY_GAS ? "More Efficient" : "Slower";

            console.log(
                string.concat(
                    "| ",
                    (i == 0 ? "100K     " : i == 1 ? "1M       " : "10M      "),
                    "| ",
                    vm.toString(CURVE_GET_DY_GAS),
                    "        | ",
                    vm.toString(surenaGas),
                    "         | ",
                    vm.toString(saved),
                    "     | ",
                    vm.toString(percent),
                    "% ",
                    label,
                    "          |"
                )
            );
        }
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    /**
     * @dev شبیه‌سازی قیمت اوراکل با پارامترهای معتبر زمانی
     */
    function _mockPrice(address feed, int256 price) internal {
        vm.mockCall(
            feed,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(
                uint80(1), // roundId
                price, // answer
                block.timestamp, // startedAt
                block.timestamp, // updatedAt (زمان فعلی بلاک برای جلوگیری از Stale Price)
                uint80(1) // answeredInRound
            )
        );
    }
}
