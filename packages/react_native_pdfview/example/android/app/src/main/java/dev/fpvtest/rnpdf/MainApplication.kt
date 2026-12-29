package dev.fpvtest.rnpdf

import android.app.Application
import com.facebook.react.PackageList
import com.facebook.react.ReactApplication
import com.facebook.react.ReactNativeApplicationEntryPoint.loadReactNative
import com.facebook.react.defaults.DefaultReactHost.getDefaultReactHost

class MainApplication : Application(), ReactApplication {
    override val reactHost by lazy {
        getDefaultReactHost(context = applicationContext, packageList = PackageList(this).packages)
    }

    override fun onCreate() {
        super.onCreate()
        val sample = cacheDir.resolve("samples/demo-text.pdf")
        sample.parentFile?.mkdirs()
        assets.open(sample.name).use { input -> sample.outputStream().use { input.copyTo(it) } }
        loadReactNative(this)
    }
}
