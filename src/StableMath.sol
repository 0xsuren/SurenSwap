// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

library StableMath {
    // تابع محاسبه P داینامیک بر اساس انحراف قیمت
    function calculateDynamicP(uint256 reserveA, uint256 reserveB, uint256 pBase) internal pure returns (uint256) {
        uint256 ratio = (reserveA * 1e18) / reserveB;
        // اگر نسبت از حد امن خارج شد، P را به سمت ۲ میل بده
        if (ratio > 1.05e18 || ratio < 0.95e18) {
            return 2; 
        }
        return pBase;
    }
    
    // اینجا فرمول x^p + y^p = k را پیاده کن
}