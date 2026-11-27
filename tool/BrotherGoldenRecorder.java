// BrotherGoldenRecorder.java
// Golden Test Fixture Recording Harness from Original .jar + libcreatedata.so
// Specified in Section 5.1 of dart-port-plan.md
package com.brother.ptouch.sdk.test;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;

public class BrotherGoldenRecorder {
    private final Path fixtureDir;

    public BrotherGoldenRecorder(String outputPath) throws IOException {
        this.fixtureDir = Paths.get(outputPath);
        Files.createDirectories(fixtureDir);
    }

    /**
     * Records a raw 32-byte status packet fixture and its manifest metadata.
     */
    public void recordStatusFixture(String testId, byte[] raw32Bytes, int expectedErrorCode) throws IOException {
        String json = String.format(
            "{\n  \"testId\": \"%s\",\n  \"rawStatusHex\": \"%s\",\n  \"errorCode\": %d,\n  \"modelCode\": %d,\n  \"seriesCode\": %d\n}\n",
            testId,
            bytesToHex(raw32Bytes),
            expectedErrorCode,
            raw32Bytes[4] & 0xFF,
            raw32Bytes[3] & 0xFF
        );
        Files.write(fixtureDir.resolve(testId + "_manifest.json"), json.getBytes("UTF-8"));
        Files.write(fixtureDir.resolve(testId + "_input.bin"), raw32Bytes);
    }

    public static String bytesToHex(byte[] bytes) {
        StringBuilder sb = new StringBuilder();
        for (byte b : bytes) {
            sb.append(String.format("%02X ", b));
        }
        return sb.toString().trim();
    }
}

