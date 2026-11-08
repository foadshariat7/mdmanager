// Persian text needs the zero-width non-joiner (U+200C) to be spelled correctly.
// swiftlint:disable invisible_character
import Foundation

enum WelcomeNotes {
    static let notes: [(String, String)] = [
        ("Welcome to MarkVault", """
        ---
        title: Welcome to MarkVault
        tags: [getting-started, writing]
        ---
        # A little space for big ideas.

        Your notes, beautifully connected. MarkVault is a quiet place to think, write, and make sense of what you know.

        > **Make yourself at home.**
        > Open a folder to bring your Markdown files together. Your notes stay exactly where they belong — on your Mac.

        ## Start with a thought

        Every great idea starts with a few words. Switch to **Editor** or **Split** above and make this note your own. Changes save automatically.

        - [x] Find a calmer place to write
        - [ ] Open your first vault
        - [ ] Create something worth keeping

        ## Plain text. Possibilities everywhere.

        Markdown keeps your writing simple and portable. A little formatting goes a long way:

        | Write this | Make it yours |
        | :--- | :--- |
        | **Bold ideas** | Give something emphasis |
        | *A softer voice* | Add a little nuance |
        | `inline code` | Keep the details precise |

        ## A home for every language

        Write naturally in English, فارسی, العربية, or עברית. Use the direction menu to choose automatic, left-to-right, or right-to-left layout.

        ## Keep your flow

        Press **⌘N** for a new note, **⌘P** to find one, and **⌘⇧P** to open the command palette. The outline on the right helps you find your way through longer thoughts.

        ---
        Made for your words. Stored on your Mac.
        """),
        ("The writing desk", """
        ---
        tags: [writing]
        ---
        # The writing desk

        A small ritual for a clear mind.

        ## Before you begin
        - [ ] Choose one idea to explore
        - [ ] Give it a working title
        - [ ] Write without editing for five minutes

        ## A place to begin

        What have you noticed lately that deserves a closer look?

        ## Notes to yourself

        > You don't need the whole story to write the first sentence.

        ## A small example

        ```swift
        struct Thought {
            let words: String
            let worthKeeping: Bool
        }
        ```
        """),
        ("نوشتن بدون مرز", """
        ---
        title: نوشتن بدون مرز
        dir: rtl
        tags: [writing, فارسی]
        ---
        # نوشتن بدون مرز

        اینجا فضایی آرام برای فکر کردن و نوشتن است. یادداشت‌های شما همیشه به صورت فایل‌های Markdown روی مک باقی می‌مانند.

        ## کلمات در کنار هم

        می‌توانید فارسی و English را در یک جمله بنویسید. کدهایی مانند `let message = "سلام"` همواره از چپ به راست نمایش داده می‌شوند.

        > هر ایدهٔ بزرگ، با یک جملهٔ کوچک آغاز می‌شود.

        - [x] یک فضای تازه برای نوشتن
        - [ ] ثبت یک ایدهٔ جدید
        - [ ] مرور یادداشت‌های امروز

        ## جدول یادداشت‌ها

        | موضوع | وضعیت |
        | --- | --- |
        | پژوهش | در حال انجام |
        | نوشتن | آماده |

        ```swift
        let greeting = "سلام دنیا"
        print(greeting)
        ```
        """),
        ("أفكار تستحق الاحتفاظ", """
        ---
        dir: rtl
        tags: [العربية]
        ---
        # أفكار تستحق الاحتفاظ

        مساحة هادئة للكتابة والتفكير. تبقى ملفات Markdown على جهازك.

        ## بداية جديدة
        - [ ] اكتب فكرة واحدة
        - [ ] أضف عنوانًا واضحًا

        يمكنك استخدام English والأرقام 123 داخل النص العربي، مع إبقاء `code` في اتجاهه الصحيح.
        """),
        ("מקום למחשבות", """
        ---
        dir: rtl
        tags: [עברית]
        ---
        # מקום למחשבות

        מרחב שקט לכתיבה ולמחשבה. הקבצים נשארים במחשב שלך.

        ## להתחיל בקטן
        - [ ] לכתוב רעיון אחד
        - [ ] לתת לו כותרת

        אפשר לשלב English וגם `code` בתוך הטקסט.
        """)
    ]
}
// swiftlint:enable invisible_character
