# فایل‌های سرور Shavix 5 (PocketBase 0.23+)

این پوشه را **کنار `pb_data`** روی سرور کپی کن:

```
pb_hooks/shavix.pb.js        ← routeها و کنترل‌های امنیتی
pb_hooks/shavix_lib.js       ← توابع کمکی (require می‌شود)
pb_migrations/1765200000_shavix_v5_classes.js  ← collectionها و قوانین
```

بعد PocketBase را ری‌استارت کن؛ migration خودکار اجرا می‌شود.
راهنمای کامل قدم‌به‌قدم (پشتیبان‌گیری، تست، برگشت): `../GUIDE_v5_FA.md` بخش ۱.

هیچ رمزی در این فایل‌ها نیست. متغیر محیطی اختیاری: `SHAVIX_GOOGLE_CLIENT_IDS` (فهرست Client IDهای مجاز با کاما).
