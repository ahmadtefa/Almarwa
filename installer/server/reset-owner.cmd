@echo off
rem إعادة تعيين كلمة مرور صاحب المحل — المروه لايت. محلي بس، ومحتاج البرنامج يكون مفتوح.
chcp 65001 >nul
setlocal
set "HERE=%~dp0"
echo.
echo   إعادة تعيين كلمة مرور صاحب المحل — المروه لايت
echo   بتغيّر كلمة مرور المالك بس. مفيش أي بيانات تانية بتتغير.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = Read-Host -AsSecureString 'اكتب كلمة المرور الجديدة (6 حروف أو أكتر)'; $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s); $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b); $plain | & '%HERE%almarwa-node.exe' '%HERE%server\reset-owner.mjs' --reset-owner-password"
echo.
pause
