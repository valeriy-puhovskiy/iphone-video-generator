# העלאה ל־GitHub והרצת הבנייה — צעדים מדויקים

הפרויקט כבר מוכן כריפו git מקומי עם commit. כדי ש־GitHub Actions יבנה
IPA על Mac בענן צריך חשבון GitHub (חינם) — את זה רק ולרי יכול לפתוח.

## א. פתיחת חשבון וריפו (פעם אחת, מהטלפון או מהמחשב)

1. היכנס ל־github.com ← **Sign up** ← צור חשבון עם האימייל שלך.
2. לחץ **+** למעלה ← **New repository**.
3. שם: `iphone-video-generator`. בחר **Private**. אל תסמן שום תיבה נוספת
   (בלי README, בלי .gitignore — כבר יש בפרויקט).
4. לחץ **Create repository**. GitHub יציג כתובת כמו
   `https://github.com/<השם-שלך>/iphone-video-generator.git`.

## ב. העלאת הפרויקט

מהמחשב Windows (צריך Git מ־git-scm.com), בתוך תיקיית הפרויקט:

```bash
git remote add origin https://github.com/<השם-שלך>/iphone-video-generator.git
git branch -M main
git push -u origin main
```

בפעם הראשונה GitHub יבקש להתחבר בדפדפן — אשר.

> שים לב: ריפו פרטי מקבל מכסת דקות Actions חינמית מוגבלת, ודקות macOS
> נספרות פי 10. הבנייה הזו אמורה לקחת בערך 5–15 דקות macOS. אם נגמרת
> המכסה, אפשר להפוך את הריפו לציבורי (Actions חינם בלי הגבלה) — הקוד לא
> מכיל סודות, אבל ההחלטה שלך.

## ג. הרצת הבנייה וקבלת ה־IPA

1. בריפו ב־GitHub ← לשונית **Actions**.
2. הבנייה **Build unsigned IPA** תרוץ לבד אחרי ה־push (או לחץ
   **Run workflow**).
3. חכה ל־✓ ירוק. אם יש ✗ אדום — פתח את הלוג, צלם/העתק את השגיאה ושלח
   ל־Muse לתיקון.
4. בתחתית עמוד הריצה, תחת **Artifacts**, הורד
   `IPhoneVideoGenerator-unsigned-ipa` וחלץ את קובץ ה־`.ipa`.

## ד. התקנה על האייפון בחינם

המשך לפי `INSTALL_FREE_HE.md`: Sideloadly מהמחשב + Apple ID חינמי +
Developer Mode. בלי חשבון מפתח בתשלום.

## מה הבנייה עושה

`Scripts/fetch-mirage.sh` מוריד את מנוע Mirage בגרסה נעוצה
(`f7cb117…`) ואת ה־XCFramework המקומפל שלו (`sdcpp-0.4.3`, עם בדיקת
digest), ואז XcodeGen + xcodebuild מקמפלים ובונים IPA לא חתום.
שום קובץ ענק לא נשמר בריפו.
