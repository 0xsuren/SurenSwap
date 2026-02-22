// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {StableSwapPool} from "../src/StableSwapPool.sol";
import {AddressBook} from "./utils/AddressBook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface ICurve3Pool {
    function exchange(int128 i, int128 j, uint256 dx, uint256 min_dy) external;
    function balances(uint256 i) external view returns (uint256);
}

interface ISwapRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }
    function exactInputSingle(
        ExactInputSingleParams calldata params
    ) external payable returns (uint256 amountOut);
}

contract SurenaExecutionForkTest is Test {
    ICurve3Pool internal constant CURVE_3POOL = ICurve3Pool(
        AddressBook.CURVE_3POOL
    );
    ISwapRouter internal constant V3_ROUTER = ISwapRouter(
        0xE592427A0AEce92De3Edee1F18E0157C05861564
    );

    IERC20 internal constant DAI = IERC20(AddressBook.DAI);
    IERC20 internal constant USDC = IERC20(AddressBook.USDC);

    uint256 internal constant DECIMALS = 1e6;

    uint256[4] internal SIZES_18 = [
        uint256(100_000 * 1e18),
        uint256(1_000_000 * 1e18),
        uint256(10_000_000 * 1e18),
        uint256(100_000_000 * 1e18)
    ];

    address internal trader = address(0xB0B);
    StableSwapPool internal surena;

    uint256 internal poolDai;
    uint256 internal poolUsdc;

    function setUp() public {
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"));

        surena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            2000
        );

        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);

        // Read Curve's real reserves for fair comparison
        poolDai = CURVE_3POOL.balances(0);
        poolUsdc = CURVE_3POOL.balances(1);

        surena.set_balances(poolDai, poolUsdc);

        deal(AddressBook.DAI, address(surena), poolDai);
        deal(AddressBook.USDC, address(surena), poolUsdc);

        deal(AddressBook.DAI, trader, 150_000_000 * 1e18);

        vm.startPrank(trader);
        DAI.approve(AddressBook.CURVE_3POOL, type(uint256).max);
        DAI.approve(address(surena), type(uint256).max);
        DAI.approve(address(V3_ROUTER), type(uint256).max);
        vm.stopPrank();
    }

    function testExecutionComparison_DAI_to_USDC() public {
        emit log("===========================================================================");
        emit log("FAIR EXECUTION: SURENA vs CURVE vs UNI V3 (Matching Curve Reserves)");
        emit log("===========================================================================");
        emit log(
            string.concat("Pool DAI:  ", vm.toString(poolDai / 1e18), " DAI")
        );
        emit log(
            string.concat("Pool USDC: ", vm.toString(poolUsdc / DECIMALS), " USDC")
        );
        emit log("---------------------------------------------------------------------------");
        emit log(
            "| Size  | CurveOut | V3Out    | SurenaOut | CurveGas | V3Gas    | SurenaGas | Winner       |"
        );
        emit log(
            "|-------|----------|----------|-----------|----------|----------|-----------|--------------|"
        );

        for (uint256 i = 0; i < SIZES_18.length; i++) {
            uint256 amountIn = SIZES_18[i];
            uint256 snap = vm.snapshotState();

            uint256 curveOut; uint256 curveGas; bool curveOk;
            uint256 v3Out; uint256 v3Gas; bool v3Ok;
            uint256 surenaOut; uint256 surenaGas; bool surenaOk;

            try this.runCurveDai(amountIn) returns (uint256 out, uint256 gas_) {
                curveOut = out; curveGas = gas_; curveOk = true;
            } catch {}
            vm.revertToState(snap);

            try this.runUniV3Dai(amountIn) returns (uint256 out, uint256 gas_) {
                v3Out = out; v3Gas = gas_; v3Ok = true;
            } catch {}
            vm.revertToState(snap);

            try this.runSurenaDai(amountIn) returns (uint256 out, uint256 gas_) {
                surenaOut = out; surenaGas = gas_; surenaOk = true;
            } catch {}
            vm.revertToState(snap);

            _logRow(
                amountIn,
                curveOut, v3Out, surenaOut,
                curveGas, v3Gas, surenaGas,
                curveOk, v3Ok, surenaOk
            );
        }

        emit log(
            "|-------|----------|----------|-----------|----------|----------|-----------|--------------|"
        );
    }

    // ── Swap runners (external for try/catch) ────────────────────────

    function runCurveDai(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        CURVE_3POOL.exchange(0, 1, amountIn, 0);
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    function runUniV3Dai(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        V3_ROUTER.exactInputSingle(
            ISwapRouter.ExactInputSingleParams({
                tokenIn: address(DAI),
                tokenOut: address(USDC),
                fee: 100,
                recipient: trader,
                deadline: block.timestamp,
                amountIn: amountIn,
                amountOutMinimum: 0,
                sqrtPriceLimitX96: 0
            })
        );
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    function runSurenaDai(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        surena.exchange(0, 1, amountIn, 0);
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    // ── Logging helpers ──────────────────────────────────────────────

    function _logRow(
        uint256 amountIn,
        uint256 curveOut,
        uint256 v3Out,
        uint256 surenaOut,
        uint256 curveGas,
        uint256 v3Gas,
        uint256 surenaGas,
        bool curveOk,
        bool v3Ok,
        bool surenaOk
    ) internal {
        string memory cOutText = curveOk
            ? vm.toString(curveOut / DECIMALS)
            : "-";
        string memory v3OutText = v3Ok
            ? vm.toString(v3Out / DECIMALS)
            : "-";
        string memory sOutText = surenaOk
            ? vm.toString(surenaOut / DECIMALS)
            : "-";
        string memory cGasText = curveOk
            ? vm.toString(curveGas)
            : "-";
        string memory v3GasText = v3Ok
            ? vm.toString(v3Gas)
            : "-";
        string memory sGasText = surenaOk
            ? vm.toString(surenaGas)
            : "-";

        string memory winner = _pickWinner(
            curveOut, v3Out, surenaOut,
            curveOk, v3Ok, surenaOk
        );

        emit log(
            string(
                abi.encodePacked(
                    "| ",
                    _padRight(_amountLabel(amountIn), 5),
                    " | ",
                    _padLeft(cOutText, 8),
                    " | ",
                    _padLeft(v3OutText, 8),
                    " | ",
                    _padLeft(sOutText, 9),
                    " | ",
                    _padLeft(cGasText, 8),
                    " | ",
                    _padLeft(v3GasText, 8),
                    " | ",
                    _padLeft(sGasText, 9),
                    " | ",
                    _padRight(winner, 12),
                    " |"
                )
            )
        );
    }

    function _pickWinner(
        uint256 curveOut,
        uint256 v3Out,
        uint256 surenaOut,
        bool curveOk,
        bool v3Ok,
        bool surenaOk
    ) internal pure returns (string memory) {
        uint256 best = 0;
        string memory label = "N/A";
        if (curveOk && curveOut > best) {
            best = curveOut;
            label = "CURVE";
        }
        if (v3Ok && v3Out > best) {
            best = v3Out;
            label = "UNI V3";
        }
        if (surenaOk && surenaOut > best) {
            label = "SURENA";
        }
        return label;
    }

    function _amountLabel(uint256 amountIn) internal pure returns (string memory) {
        if (amountIn == 100_000 * 1e18) return "100K";
        if (amountIn == 1_000_000 * 1e18) return "1M";
        if (amountIn == 10_000_000 * 1e18) return "10M";
        if (amountIn == 100_000_000 * 1e18) return "100M";
        return "?";
    }

    function _padLeft(string memory str, uint256 len) internal pure returns (string memory) {
        bytes memory strBytes = bytes(str);
        if (strBytes.length >= len) return str;
        bytes memory result = new bytes(len);
        uint256 offset = len - strBytes.length;
        for (uint256 i = 0; i < offset; i++) {
            result[i] = " ";
        }
        for (uint256 i = 0; i < strBytes.length; i++) {
            result[offset + i] = strBytes[i];
        }
        return string(result);
    }

    function _padRight(string memory str, uint256 len) internal pure returns (string memory) {
        bytes memory strBytes = bytes(str);
        if (strBytes.length >= len) return str;
        bytes memory result = new bytes(len);
        for (uint256 i = 0; i < strBytes.length; i++) {
            result[i] = strBytes[i];
        }
        for (uint256 i = strBytes.length; i < len; i++) {
            result[i] = " ";
        }
        return string(result);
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
