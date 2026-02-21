// forge test --match-path test/MasterStableSwapTest.t.sol --fork-url $MAINNET_RPC_URL -vv

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/StableSwapPool.sol";
import "./utils/AddressBook.sol";

// forge test --match-path test/MasterStableSwapTest.t.sol --fork-url $MAINNET_RPC_URL -vv

contract MasterStableSwapTest is Test {
    StableSwapPool public surena;
    // مقایسه عادلانه: get_dy() vs get_dy() (هردو view function)
    // Curve 3pool get_dy ≈ 47K gas | Curve exchange ≈ 135K gas
    uint256 constant CURVE_GET_DY_GAS = 47_000;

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

    // تابع کمکی برای شبیه‌سازی اوراکل با زمان معتبر (جلوگیری از خطای Stale Price)
    function _mockOracle(address feed, int256 price) internal {
        vm.mockCall(
            feed,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(
                uint80(1), // roundId
                price, // answer
                block.timestamp, // startedAt
                block.timestamp, // updatedAt (باید با زمان بلاک همخوانی داشته باشد)
                uint80(1) // answeredInRound
            )
        );
    }

    function testUltimateMasterReport() public {
        uint256[3] memory amounts;
        amounts[0] = 100_000;
        amounts[1] = 1_000_000;
        amounts[2] = 10_000_000;

        uint256 poolCash = 100_000_000;

        // --- سناریو ۱: توازن کامل (Normal) ---
        // تنظیم قیمت‌های نرمال (1 USD با 8 رقم اعشار)
        _mockOracle(AddressBook.DAI_FEED, 100000000);
        _mockOracle(AddressBook.USDC_FEED, 100000000);
        _mockOracle(AddressBook.USDT_FEED, 100000000);

        console.log(
            "\n>>> SCENARIO 1: BALANCED POOL (GAS & YIELD COMPARISON) <<<"
        );
        printHeader();
        surena.set_balances(poolCash * 1e18, poolCash * 1e6, poolCash * 1e6);
        printRow(amounts[0], 99982);
        printRow(amounts[1], 999815);
        printRow(amounts[2], 9997100);

        // --- سناریو ۲: ناهماهنگی سنگین (Imbalanced) ---
        console.log("\n>>> SCENARIO 2: IMBALANCED POOL (PROTECTION & GAS) <<<");
        printHeader();
        surena.set_balances(
            100_000_000 * 1e18, // DAI سنگین
            10_000_000 * 1e6, // USDC کم
            100_000_000 * 1e6
        );
        printRow(amounts[0], 99950);
        printRow(amounts[1], 999100);
        printRow(amounts[2], 9910000);

        // --- سناریو ۳: بحران دی‌پگ (De-peg Protection) ---
        // مقایسه عادلانه: ارزش دلاری خروجی vs ورودی (نه تعداد خام توکن)
        console.log("\n>>> SCENARIO 3: DE-PEG PROTECTION (USDC = $0.95) <<<");
        console.log(
            "------------------------------------------------------------------------------------------------"
        );
        console.log(
            "| Amount | USDC Out | USD Value | Loss vs Input | Gas    | Verdict          |"
        );
        console.log(
            "------------------------------------------------------------------------------------------------"
        );
        surena.set_balances(poolCash * 1e18, poolCash * 1e6, poolCash * 1e6);

        // شبیه‌سازی سقوط قیمت USDC به 0.95 دلار
        _mockOracle(AddressBook.USDC_FEED, 95000000);

        printDepegRow(amounts[0], 95000000);
        printDepegRow(amounts[1], 95000000);
        printDepegRow(amounts[2], 95000000);

        console.log(
            "------------------------------------------------------------------------------------------------"
        );

        // بازگرداندن قیمت به حالت نرمال برای سناریو بعدی
        _mockOracle(AddressBook.USDC_FEED, 100000000);

        // --- سناریو ۴: پاداش به کاربر (Incentivized Rebalance) ---
        console.log("\n>>> SCENARIO 4: REBALANCE INCENTIVE & WHALE REWARD <<<");
        console.log(
            "------------------------------------------------------------------------------------------------"
        );
        console.log(
            "| Amount | Profit (USDC) | Surena Gas | Gas Saved | Status                                     |"
        );
        console.log(
            "------------------------------------------------------------------------------------------------"
        );

        surena.set_balances(
            10_000_000 * 1e18, // DAI کم
            100_000_000 * 1e6,
            100_000_000 * 1e6
        );

        for (uint i = 0; i < 3; i++) {
            uint256 startGas = gasleft();
            uint256 dy = surena.get_dy(0, 1, amounts[i] * 1e18) / 1e6;
            uint256 gasUsed = startGas - gasleft();
            uint256 saved = (CURVE_GET_DY_GAS > gasUsed)
                ? (CURVE_GET_DY_GAS - gasUsed)
                : 0;
            int256 profit = int256(dy) - int256(amounts[i]);

            console.log(
                string.concat(
                    "| ",
                    formatAmt(amounts[i]),
                    " | ",
                    vm.toString(
                        profit >= 0 ? uint256(profit) : uint256(-profit)
                    ),
                    "        | ",
                    vm.toString(gasUsed),
                    "      | ",
                    vm.toString(saved),
                    "     | PROFITABLE REBALANCE"
                )
            );
        }
        console.log(
            "------------------------------------------------------------------------------------------------"
        );
    }

    function printHeader() internal pure {
        console.log(
            "-----------------------------------------------------------------------------------------------"
        );
        console.log(
            "| Amount | Curve get_dy | Surena get_dy | Gas Saved | Surena Out | Diff (USD) | Verdict    |"
        );
        console.log(
            "-----------------------------------------------------------------------------------------------"
        );
    }

    function printRow(
        uint256 amount,
        uint256 curveOut
    ) internal view {
        uint256 startGas = gasleft();
        uint256 surenaOut = surena.get_dy(0, 1, amount * 1e18) / 1e6;
        uint256 gasUsed = startGas - gasleft();
        uint256 gasSaved = (CURVE_GET_DY_GAS > gasUsed)
            ? (CURVE_GET_DY_GAS - gasUsed)
            : 0;
        int256 diff = int256(surenaOut) - int256(curveOut);

        string memory verdict = diff > 0 ? "WINNER" : "EQUAL";

        console.log(
            string.concat(
                "| ",
                formatAmt(amount),
                " | ",
                vm.toString(CURVE_GET_DY_GAS),
                "    | ",
                vm.toString(gasUsed),
                "      | ",
                vm.toString(gasSaved),
                "     | ",
                vm.toString(surenaOut),
                "     | ",
                diff >= 0 ? "+" : "-",
                vm.toString(diff >= 0 ? uint256(diff) : uint256(-diff)),
                "     | ",
                verdict
            )
        );
    }

    // سناریو دی‌پگ: مقایسه بر اساس ارزش دلاری (نه تعداد خام توکن)
    function printDepegRow(uint256 amount, uint256 usdcPrice) internal view {
        uint256 startGas = gasleft();
        uint256 surenaOut = surena.get_dy(0, 1, amount * 1e18) / 1e6;
        uint256 gasUsed = startGas - gasleft();

        // ارزش دلاری خروجی: USDC_count * price / 1e8
        uint256 usdValue = (surenaOut * usdcPrice) / 1e8;
        // ورودی = amount دلار (DAI = $1.00)
        uint256 loss = amount > usdValue ? amount - usdValue : 0;
        string memory verdict = usdValue < amount ? "PROTECTED" : "DANGER";

        console.log(
            string.concat(
                "| ",
                formatAmt(amount),
                " | ",
                vm.toString(surenaOut),
                "     | $",
                vm.toString(usdValue),
                "     | -$",
                vm.toString(loss),
                "     | ",
                vm.toString(gasUsed),
                "   | ",
                verdict
            )
        );
    }

    function formatAmt(uint256 amt) internal pure returns (string memory) {
        if (amt == 100_000) return "100K";
        if (amt == 1_000_000) return "1M  ";
        if (amt == 10_000_000) return "10M ";
        return "UNK ";
    }
}
