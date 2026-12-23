package com.stridelikeaboss.app

import com.stridelikeaboss.app.flow.ApproveFlowTest
import com.stridelikeaboss.app.flow.LargeChangeFlowTest
import com.stridelikeaboss.app.flow.PromoteFlowTest
import com.stridelikeaboss.app.flow.RequestChangesFlowTest
import com.stridelikeaboss.app.signin.SignInTest
import org.junit.runner.RunWith
import org.junit.runners.Suite

/**
 * The gate flows: android.yml runs this class on a phone and a tablet for
 * every change, and `check_flows.sh` fails a run that left one of them out.
 * They run no accessibility checks: those measure a row the edge of a list
 * cuts, and `AccessibilityAuditTest` checks the same screens and excuses it.
 */
@RunWith(Suite::class)
@Suite.SuiteClasses(
    SignInTest::class,
    ApproveFlowTest::class,
    RequestChangesFlowTest::class,
    LargeChangeFlowTest::class,
    PromoteFlowTest::class
)
internal class FlowSuite
