// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {StableSwapPool} from "../src/StableSwapPool.sol";
import {AddressBook} from "./utils/AddressBook.sol";

// اینترفیس کوتر نسخه ۳ - برای گرفتن قیمت واقعی و زنده
interface IV3Quoter {
    function quoteExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn,
        uint160 sqrtPriceLimitX96
    ) external returns (uint256 amountOut);
}

interface ICurve {
    function get_dy(
        int128 i,
        int128 j,
        uint256 dx
    ) external view returns (uint256);
}

contract SurenaComparisonTest is Test {
    StableSwapPool public surena;

    // آدرس‌های ثابت در Mainnet
    address constant CURVE_3POOL = 0xbEbc44782C7dB0a1A60Cb6fe97d0b483032FF1C7;
    address constant V3_QUOTER = 0xb27308f9F90D607463bb33eA1BeBb41C27CE5AB6;

    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;
    address constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;

    function setUp() public {
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"));

        // ایجاد استخر سورنا با پارامتر A=2000
        surena = new StableSwapPool(
            DAI,
            USDC,
            USDT,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            AddressBook.USDT_FEED,
            2000
        );

        // قیمت‌ها را روی ۱ دلار فیکس می‌کنیم (Mock)
        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
        _mockPrice(AddressBook.USDT_FEED, 100_000_000);
    }

    function testFullComparison_Surena_Curve_UniV3() public {
        // نقدینگی ۱۰۰ میلیون دلاری در حالت متوازن
        surena.set_balances(
            100_000_000 * 1e18,
            100_000_000 * 1e6,
            100_000_000 * 1e6
        );

        console2.log(
            "\n>>> STABLESWAP BENCHMARK: SURENA vs CURVE vs UNI V3 <<<"
        );
        uint256[3] memory volumes = [uint256(100_000), 1_000_000, 10_000_000];

        for (uint256 i = 0; i < volumes.length; i++) {
            uint256 amountIn = volumes[i] * 1e6; // مقدار ورودی بر حسب USDT (6 decimal)

            // ۱. خروجی کرو (Curve)
            uint256 curveOut = ICurve(CURVE_3POOL).get_dy(2, 1, amountIn);

            // ۲. خروجی یونیسواپ نسخه ۳ (بسیار نقد و دقیق)
            uint256 v3Out = 0;
            try
                IV3Quoter(V3_QUOTER).quoteExactInputSingle(
                    USDT,
                    USDC,
                    100,
                    amountIn,
                    0
                )
            returns (uint256 out) {
                v3Out = out;
            } catch {
                v3Out = 0; // در صورت خطا
            }

            // ۳. خروجی سورنا و گاز مصرفی
            uint256 gasStart = gasleft();
            uint256 surenaOut = surena.get_dy(2, 1, amountIn);
            uint256 gasUsed = gasStart - gasleft();

            _printResult(volumes[i], curveOut, v3Out, surenaOut, gasUsed);
        }
    }

    function _printResult(
        uint256 vol,
        uint256 cOut,
        uint256 v3Out,
        uint256 sOut,
        uint256 gas
    ) internal pure {
        console2.log("--------------------------------------------------");
        console2.log(string.concat("Volume: ", vm.toString(vol), " USDT"));
        console2.log(
            string.concat("Curve Out:    ", vm.toString(cOut / 1e6), " USDC")
        );
        console2.log(
            string.concat("Uni V3 Out:   ", vm.toString(v3Out / 1e6), " USDC")
        );
        console2.log(
            string.concat("Surena Out:   ", vm.toString(sOut / 1e6), " USDC")
        );
        console2.log(string.concat("Gas (Surena): ", vm.toString(gas)));

        if (sOut >= cOut && (v3Out == 0 || sOut >= v3Out)) {
            console2.log("Verdict:      SURENA WINS");
        } else if (cOut > sOut && (v3Out == 0 || cOut >= v3Out)) {
            console2.log("Verdict:      CURVE WINS");
        } else if (v3Out > 0 && v3Out > sOut && v3Out > cOut) {
            console2.log("Verdict:      UNI V3 WINS");
        } else {
            console2.log("Verdict:      MIXED RESULTS");
        }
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
