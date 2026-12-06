# خطوات التفعيل (بالترتيب)

1. **Supabase → Authentication → Users → Add user**: اعمل مستخدم (إيميل + كلمة سر).
2. **Authentication → Sign In / Providers**: اقفل «Allow new users to sign up».
   (لو سيبته مفتوح، أي حد يقدر يعمل حساب ويدخل، والحماية تبقى ملهاش لازمة.)
3. ارفع `index.html` الجديد على الريبو، وامسح الملف القديم اللي اسمه `index` (من غير امتداد).
4. شغّل `supabase/migrations/20261205120000_require_auth_and_server_side_withdrawals.sql`
   (من SQL Editor أو `supabase db push`). بعد التشغيل الصفحة القديمة هتقف، ودي النتيجة المطلوبة.
5. افتح الموقع وسجّل دخول.

لو الـ migration اتشغّلت قبل ما ترفع الصفحة الجديدة، الموقع هيبان فاضي لحد ما ترفعها.