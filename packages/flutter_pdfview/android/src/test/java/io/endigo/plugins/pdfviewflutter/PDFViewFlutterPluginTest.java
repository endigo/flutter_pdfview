package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.ArgumentCaptor;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

import java.nio.ByteBuffer;

import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.StandardMethodCodec;
import io.flutter.plugin.platform.PlatformViewRegistry;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class PDFViewFlutterPluginTest {
    @Test
    public void registersDocumentsWithoutAViewAndRemovesTheHandlerOnDetach() {
        String channel = "plugins.endigo.io/pdf_documents";
        FlutterPluginBinding binding = mock(FlutterPluginBinding.class);
        BinaryMessenger messenger = mock(BinaryMessenger.class);
        when(binding.getBinaryMessenger()).thenReturn(messenger);
        when(binding.getPlatformViewRegistry()).thenReturn(mock(PlatformViewRegistry.class));
        when(binding.getApplicationContext()).thenReturn(RuntimeEnvironment.getApplication());

        PDFViewFlutterPlugin plugin = new PDFViewFlutterPlugin();
        plugin.onAttachedToEngine(binding);
        ArgumentCaptor<BinaryMessenger.BinaryMessageHandler> handler =
                ArgumentCaptor.forClass(BinaryMessenger.BinaryMessageHandler.class);
        verify(messenger).setMessageHandler(eq(channel), handler.capture());

        StandardMethodCodec codec = StandardMethodCodec.INSTANCE;
        ByteBuffer request = codec.encodeMethodCall(new MethodCall("isSupported", null));
        BinaryMessenger.BinaryReply reply = mock(BinaryMessenger.BinaryReply.class);
        request.flip();
        handler.getValue().onMessage(request, reply);
        ArgumentCaptor<ByteBuffer> response = ArgumentCaptor.forClass(ByteBuffer.class);
        verify(reply).reply(response.capture());
        response.getValue().flip();
        assertEquals(true, codec.decodeEnvelope(response.getValue()));

        plugin.onDetachedFromEngine(binding);
        verify(messenger).setMessageHandler(channel, null);
    }
}
