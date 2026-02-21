// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

library AddressBook {
    // آدرس توکن‌های اصلی (Mainnet)
    address public constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;
    address public constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address public constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;

    // آدرس فیدهای قیمت Chainlink (اصلاح‌شده با checksum درست)
    address public constant DAI_FEED =
        0xAed0c38402a5d19df6E4c03F4E2DceD6e29c1ee9;

    address public constant USDC_FEED =
        0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6;

    address public constant USDT_FEED =
        0x3E7d1eAB13ad0104d2750B8863b489D65364e32D;

    // آدرس استخر Curve 3Pool (3CRV pool) - این یکی درست بود
    address public constant CURVE_3POOL =
        0xbEbc44782C7dB0a1A60Cb6fe97d0b483032FF1C7;
}
