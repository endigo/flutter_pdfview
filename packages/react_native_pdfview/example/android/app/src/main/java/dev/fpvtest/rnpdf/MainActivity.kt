package dev.fpvtest.rnpdf

import com.facebook.react.ReactActivity
import com.facebook.react.defaults.DefaultReactActivityDelegate

class MainActivity : ReactActivity() {
    override fun getMainComponentName() = "PdfExample"
    override fun createReactActivityDelegate() = DefaultReactActivityDelegate(this, mainComponentName)
}
