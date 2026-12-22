package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.platform.PlatformViewRegistry;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class PDFViewFlutterPluginTest {
    @Test
    public void leavesDocumentChannelUnregisteredForDartUnsupportedFallback() {
        FlutterPluginBinding binding = mock(FlutterPluginBinding.class);
        BinaryMessenger messenger = mock(BinaryMessenger.class);
        when(binding.getBinaryMessenger()).thenReturn(messenger);
        when(binding.getPlatformViewRegistry()).thenReturn(mock(PlatformViewRegistry.class));

        PDFViewFlutterPlugin plugin = new PDFViewFlutterPlugin();
        plugin.onAttachedToEngine(binding);
        plugin.onDetachedFromEngine(binding);

        verifyNoInteractions(messenger);
    }
}
