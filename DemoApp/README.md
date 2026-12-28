# The demo shop

A small, made-up grocery shop. Its test results are the sample report on the
[demo site](https://xctesthtmlreport.github.io/XCTestHTMLReport/report/).

The app and its tests exist only for that report. `swift test` reads none of
this: its fixtures come from `XCTestHTMLReportSampleApp`, so you can change the
shop without moving a fixture or a count.

## What the report shows

| Result | Test | Why |
|---|---|---|
| Failed | `testDiscountCodeCountsOnlyOnce` | A real bug, left in on purpose: the shop takes the discount off again when the same code is used twice |
| Mixed | `testPlaceOrder` | The shop is slow to confirm every other order, so the first run fails and the retry passes |
| Expected failure | `testSearchIgnoresAccents` | A known gap: "jalapeno" does not find "Jalapeño peppers" |
| Skipped | `testScanBarcode` | The simulator has no camera |
| Several arguments | `deliveryIsFreeFrom30Dollars` | One test, run with three baskets. The page lists them as three rows called "Iteration 1" |
| Passed | All others | |

Please do not fix the first three. Use no names, logos or data of real people
or companies.

Xcode keeps a screen recording only for a run that failed, so the recordings
are of the failed test and of the first try to place an order.

## Making the report

```bash
./scripts/prepare_demo.sh
swift run xchtmlreport -i -o _site DemoApp/DemoResults.xcresult
open _site/index.html
```

The first command runs the test plan `Demo.xctestplan` on a simulator and then
`scripts/verify_demo.py`, which refuses results that differ from the table above
or lack a recording. When you add or change a test, change the list in that
script as well. The app needs Xcode 16 or later.
