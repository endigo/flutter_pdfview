package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import com.github.barteksc.pdfviewer.util.Constants;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;

import java.util.Collections;

/**
 * Density-aware quality defaults and boolean param fallbacks for #158.
 *
 * AndroidPdfViewer exposes process-wide statics ({@link Constants#THUMBNAIL_RATIO},
 * {@link Constants.Cache}). These tests restore them after each case.
 */
public class FlutterPDFViewQualityDefaultsTest {

    private float originalThumbnailRatio;
    private int originalCacheSize;
    private int originalThumbnailCacheSize;

    @Before
    public void setUp() {
        originalThumbnailRatio = Constants.THUMBNAIL_RATIO;
        originalCacheSize = Constants.Cache.CACHE_SIZE;
        originalThumbnailCacheSize = Constants.Cache.THUMBNAILS_CACHE_SIZE;
    }

    @After
    public void tearDown() {
        Constants.THUMBNAIL_RATIO = originalThumbnailRatio;
        Constants.Cache.CACHE_SIZE = originalCacheSize;
        Constants.Cache.THUMBNAILS_CACHE_SIZE = originalThumbnailCacheSize;
    }

    // ------------------------------------------------- cacheSizesForDensity

    @Test
    public void cacheSizes_justBelow2x_stillBaseline() {
        assertArrayEquals(
                new int[]{
                        FlutterPDFView.BASE_PAGE_PART_CACHE_SIZE,
                        FlutterPDFView.BASE_THUMBNAIL_CACHE_SIZE
                },
                FlutterPDFView.cacheSizesForDensity(1.99f));
    }

    @Test
    public void cacheSizes_xhdpi() {
        assertArrayEquals(new int[]{150, 10}, FlutterPDFView.cacheSizesForDensity(2.0f));
    }

    // ----------------------------------------- applyDisplayQualityDefaults

    @Test
    public void applyDefaults_raisesCacheOnHighDpi() {
        Constants.Cache.CACHE_SIZE = FlutterPDFView.BASE_PAGE_PART_CACHE_SIZE;
        Constants.Cache.THUMBNAILS_CACHE_SIZE = FlutterPDFView.BASE_THUMBNAIL_CACHE_SIZE;
        FlutterPDFView.applyDisplayQualityDefaults(3.0f, Collections.emptyMap());
        assertEquals(180, Constants.Cache.CACHE_SIZE);
        assertEquals(12, Constants.Cache.THUMBNAILS_CACHE_SIZE);
    }

    @Test
    public void applyDefaults_neverLowersExistingLargerCache() {
        Constants.Cache.CACHE_SIZE = 500;
        Constants.Cache.THUMBNAILS_CACHE_SIZE = 40;
        FlutterPDFView.applyDisplayQualityDefaults(3.0f, Collections.emptyMap());
        assertEquals(500, Constants.Cache.CACHE_SIZE);
        assertEquals(40, Constants.Cache.THUMBNAILS_CACHE_SIZE);
    }

    // --------------------------------------------- getBoolean with default

    @Test
    public void getBoolean_withDefault_missingKey_returnsDefault() {
        assertTrue(FlutterPDFView.getBoolean(Collections.emptyMap(), "useBestQuality", true));
        assertFalse(FlutterPDFView.getBoolean(Collections.emptyMap(), "useBestQuality", false));
    }

}
