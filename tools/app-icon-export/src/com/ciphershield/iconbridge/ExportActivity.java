package com.ciphershield.iconbridge;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.WindowManager;
import android.widget.TextView;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.text.Collator;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.TimeZone;

/**
 * 通过 PackageManager 读取已安装应用的公开图标与标签，渲染为 PNG 并写入
 * /sdcard/Android/data/com.ciphershield.iconbridge/files/：
 *
 *   icons/&lt;package&gt;.png   应用图标
 *   apps.json            完整索引（应用名、包名、版本、图标相对路径）
 *   apps.csv             同上，表格格式（UTF-8 BOM）
 *   status.json          进度/完成状态，供 PC 端轮询
 *
 * 由 adb shell am start 显式启动，无需界面交互。不需要 Root，不读取应用数据。
 */
public final class ExportActivity extends Activity {
    private static final int DEFAULT_SIZE = 256;
    private static final String SHAPE_SQUIRCLE = "squircle";
    private static final String SHAPE_CIRCLE = "circle";
    private static final String SHAPE_SQUARE = "square";

    private TextView statusView;
    private volatile boolean running = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        statusView = new TextView(this);
        statusView.setGravity(Gravity.CENTER);
        statusView.setTextColor(Color.parseColor("#1B1B1F"));
        statusView.setTextSize(16f);
        statusView.setPadding(48, 48, 48, 48);
        statusView.setText("正在导出应用图标…");
        setContentView(statusView);
        beginExport(getIntent());
    }

    /**
     * 辅助 Activity 可能仍停留在任务栈顶，此时 am start 只回调 onNewIntent 而不会再次
     * onCreate。若上一次导出已结束，就用新 Intent 重新开始；否则新参数会被忽略并卡住。
     */
    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (!running) {
            beginExport(intent);
        }
    }

    private void beginExport(Intent intent) {
        running = true;
        statusView.setText("正在导出应用图标…");
        final int size = clamp(intent.getIntExtra("size", DEFAULT_SIZE), 32, 1024);
        final String shape = normalizeShape(intent.getStringExtra("shape"));
        final boolean includeSystem = intent.getBooleanExtra("includeSystem", false);
        final String runId = intent.getStringExtra("runId");
        final String safeRunId = runId == null ? "" : runId;

        Thread worker = new Thread(new Runnable() {
            @Override
            public void run() {
                String finalMessage;
                try {
                    ExportResult result = exportAll(size, shape, includeSystem, safeRunId);
                    finalMessage = "导出完成\n共 " + result.exported + " 个图标"
                            + (result.failedCount > 0 ? "，失败 " + result.failedCount + " 个" : "")
                            + "\n请回到电脑继续";
                } catch (Throwable t) {
                    finalMessage = "导出失败：" + String.valueOf(t.getMessage());
                    try {
                        writeErrorStatus(safeRunId, t);
                    } catch (Throwable ignored) {
                        // 状态文件也写不了时仍把错误显示在界面上
                    }
                }
                final String shown = finalMessage;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        statusView.setText(shown);
                        running = false;
                    }
                });
            }
        }, "icon-export");
        worker.start();
    }

    private void writeErrorStatus(String runId, Throwable t) throws IOException {
        File root = getExportRoot();
        if (root == null) {
            return;
        }
        String json = "{\n"
                + "  \"state\": \"error\",\n"
                + "  \"done\": true,\n"
                + "  \"runId\": " + quote(runId) + ",\n"
                + "  \"message\": " + quote(String.valueOf(t.getMessage())) + ",\n"
                + "  \"errorClass\": " + quote(t.getClass().getName()) + "\n"
                + "}\n";
        writeTextAtomic(new File(root, "status.json"), json);
    }

    /** 导出目录的应用专属外部根目录（adb shell 可直接 pull）。 */
    private File getExportRoot() {
        File external = getExternalFilesDir(null);
        if (external == null) {
            return null;
        }
        if (!external.exists()) {
            //noinspection ResultOfMethodCallIgnored
            external.mkdirs();
        }
        return external;
    }

    @SuppressWarnings("deprecation")
    private ExportResult exportAll(int size, String shape, boolean includeSystem, String runId) throws IOException {
        PackageManager pm = getPackageManager();
        File root = getExportRoot();
        if (root == null) {
            throw new IOException("外部存储不可用，无法写出图标");
        }
        File iconsDir = new File(root, "icons");
        deleteRecursively(iconsDir);
        if (!iconsDir.mkdirs() && !iconsDir.isDirectory()) {
            throw new IOException("无法创建导出目录: " + iconsDir);
        }
        File statusFile = new File(root, "status.json");
        File indexFile = new File(root, "apps.json");
        File csvFile = new File(root, "apps.csv");
        //noinspection ResultOfMethodCallIgnored
        statusFile.delete();
        //noinspection ResultOfMethodCallIgnored
        indexFile.delete();
        //noinspection ResultOfMethodCallIgnored
        csvFile.delete();

        final Collator collator = Collator.getInstance(Locale.CHINA);
        List<AppRow> rows = new ArrayList<>();
        List<ApplicationInfo> installedApps;
        if (Build.VERSION.SDK_INT >= 33) {
            installedApps = pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0));
        } else {
            installedApps = pm.getInstalledApplications(0);
        }
        // 合并两个来源：
        //  1) getInstalledApplications —— 依赖 QUERY_ALL_PACKAGES；
        //  2) 查询 MAIN/LAUNCHER 的 ResolveInfo —— 依赖清单里的 <queries> 声明，
        //     部分定制系统（如澎湃 OS）会忽略 1) 的权限，但 2) 仍能拿到所有桌面应用。
        List<ApplicationInfo> allApps = new ArrayList<>();
        Set<String> seenPackages = new HashSet<>();
        for (ApplicationInfo ai : installedApps) {
            if (seenPackages.add(ai.packageName)) {
                allApps.add(ai);
            }
        }
        int installedCount = allApps.size();
        int launcherCount = 0;
        try {
            Intent launcherIntent = new Intent(Intent.ACTION_MAIN);
            launcherIntent.addCategory(Intent.CATEGORY_LAUNCHER);
            List<ResolveInfo> resolved;
            if (Build.VERSION.SDK_INT >= 33) {
                resolved = pm.queryIntentActivities(launcherIntent, PackageManager.ResolveInfoFlags.of(0));
            } else {
                resolved = pm.queryIntentActivities(launcherIntent, 0);
            }
            launcherCount = resolved.size();
            for (ResolveInfo ri : resolved) {
                ApplicationInfo ai = ri.activityInfo == null ? null : ri.activityInfo.applicationInfo;
                if (ai != null && seenPackages.add(ai.packageName)) {
                    allApps.add(ai);
                }
            }
        } catch (Throwable ignored) {
            // 查询失败时仍使用已拿到的 getInstalledApplications 结果
        }
        for (ApplicationInfo ai : allApps) {
            if (getPackageName().equals(ai.packageName)) {
                continue; // 不导出辅助工具自身
            }
            boolean system = (ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
            if (system && !includeSystem) {
                continue;
            }
            String label;
            try {
                label = String.valueOf(ai.loadLabel(pm)).trim();
            } catch (Throwable t) {
                label = "";
            }
            if (label.isEmpty()) {
                label = ai.packageName;
            }
            rows.add(new AppRow(ai, label, system));
        }
        Collections.sort(rows, new Comparator<AppRow>() {
            @Override
            public int compare(AppRow a, AppRow b) {
                int c = collator.compare(a.label, b.label);
                return c != 0 ? c : a.info.packageName.compareTo(b.info.packageName);
            }
        });

        final int total = rows.size();
        long startedAt = System.currentTimeMillis();
        writeStatus(statusFile, runId, "running", total, 0, 0, 0, size, shape, includeSystem, null, null);

        List<String> appJson = new ArrayList<>();
        List<String> failures = new ArrayList<>();
        StringBuilder csv = new StringBuilder();
        csv.append('\uFEFF');
        csv.append("序号,应用名称,包名,版本名,版本号,图标文件,是否系统应用\r\n");

        int exported = 0;
        int processed = 0;
        for (AppRow row : rows) {
            processed++;
            ApplicationInfo ai = row.info;
            String pkg = ai.packageName;
            String versionName = "";
            long versionCode = 0L;
            try {
                PackageInfo pi;
                if (Build.VERSION.SDK_INT >= 33) {
                    pi = pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0));
                } else {
                    pi = pm.getPackageInfo(pkg, 0);
                }
                versionName = pi.versionName == null ? "" : pi.versionName;
                versionCode = Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode;
            } catch (Throwable ignored) {
                // 版本读不到不影响图标导出
            }
            String iconName = safeFilePart(pkg) + ".png";
            String relPath = "icons/" + iconName;
            try {
                Drawable drawable = pm.getApplicationIcon(ai);
                Bitmap bitmap = renderIcon(drawable, size, shape);
                File target = new File(iconsDir, iconName);
                FileOutputStream fos = new FileOutputStream(target);
                boolean ok;
                try {
                    ok = bitmap.compress(Bitmap.CompressFormat.PNG, 100, fos);
                    fos.flush();
                } finally {
                    fos.close();
                    bitmap.recycle();
                }
                if (!ok) {
                    //noinspection ResultOfMethodCallIgnored
                    target.delete();
                    throw new IOException("PNG 编码失败");
                }
                exported++;
                appJson.add("    {\"name\": " + quote(row.label)
                        + ", \"package\": " + quote(pkg)
                        + ", \"versionName\": " + quote(versionName)
                        + ", \"versionCode\": " + versionCode
                        + ", \"file\": " + quote(relPath)
                        + ", \"system\": " + row.system + "}");
                csv.append(exported).append(',')
                        .append(csvField(row.label)).append(',')
                        .append(csvField(pkg)).append(',')
                        .append(csvField(versionName)).append(',')
                        .append(versionCode).append(',')
                        .append(csvField(relPath)).append(',')
                        .append(row.system ? "是" : "否").append("\r\n");
            } catch (Throwable t) {
                String reason = t.getClass().getSimpleName() + ": " + String.valueOf(t.getMessage());
                failures.add("    {\"name\": " + quote(row.label) + ", \"package\": " + quote(pkg)
                        + ", \"error\": " + quote(reason) + "}");
            }

            writeStatus(statusFile, runId, "running", total, processed, exported, failures.size(),
                    size, shape, includeSystem, null, null);
            if (processed % 4 == 0 || processed == total) {
                final String progress = "正在导出应用图标… " + processed + " / " + total + "\n已成功 " + exported
                        + (failures.isEmpty() ? "" : "，失败 " + failures.size());
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (statusView != null) {
                            statusView.setText(progress);
                        }
                    }
                });
            }
        }

        long elapsedMs = System.currentTimeMillis() - startedAt;
        Date now = new Date();
        SimpleDateFormat iso = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US);
        iso.setTimeZone(TimeZone.getTimeZone("UTC"));
        String generatedAt = iso.format(now);

        StringBuilder json = new StringBuilder();
        json.append("{\n");
        json.append("  \"tool\": \"app-icon-export\",\n");
        json.append("  \"generatedAt\": ").append(quote(generatedAt)).append(",\n");
        json.append("  \"device\": {\"manufacturer\": ").append(quote(Build.MANUFACTURER))
                .append(", \"model\": ").append(quote(Build.MODEL))
                .append(", \"android\": ").append(quote(Build.VERSION.RELEASE))
                .append(", \"sdk\": ").append(Build.VERSION.SDK_INT).append("},\n");
        json.append("  \"options\": {\"size\": ").append(size)
                .append(", \"shape\": ").append(quote(shape))
                .append(", \"includeSystem\": ").append(includeSystem).append("},\n");
        json.append("  \"discovered\": {\"installed\": ").append(installedCount)
                .append(", \"launcher\": ").append(launcherCount).append("},\n");
        json.append("  \"total\": ").append(total).append(",\n");
        json.append("  \"exported\": ").append(exported).append(",\n");
        json.append("  \"failedCount\": ").append(failures.size()).append(",\n");
        json.append("  \"apps\": [\n");
        json.append(joinLines(appJson)).append("\n  ],\n");
        json.append("  \"failed\": [\n");
        json.append(joinLines(failures)).append("\n  ]\n");
        json.append("}\n");
        writeTextAtomic(indexFile, json.toString());
        writeTextAtomic(csvFile, csv.toString());
        writeStatus(statusFile, runId, "done", total, total, exported, failures.size(),
                size, shape, includeSystem, null, elapsedMs);
        return new ExportResult(exported, failures.size());
    }

    private static String joinLines(List<String> lines) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < lines.size(); i++) {
            if (i > 0) {
                sb.append(",\n");
            }
            sb.append(lines.get(i));
        }
        return sb.toString();
    }

    // ------------------------------------------------------------------ 渲染

    private static Bitmap renderIcon(Drawable drawable, int size, String shape) {
        Bitmap out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(out);
        // 先按目标形状裁剪 Canvas，再进行绘制：圆形/圆角方形之外保持透明。
        clipToShape(canvas, size, shape);
        if (drawable instanceof AdaptiveIconDrawable) {
            // Adaptive Icon 的图层是 108dp，桌面只显示中间 72dp 的可见区。
            // 先把 108dp 完整画到更大的位图，再裁出中间 72dp 并缩放到目标尺寸。
            int full = Math.max(size, Math.round(size * 108f / 72f));
            Bitmap layers = Bitmap.createBitmap(full, full, Bitmap.Config.ARGB_8888);
            Canvas layerCanvas = new Canvas(layers);
            drawable.setBounds(0, 0, full, full);
            drawable.draw(layerCanvas);
            int inset = Math.round(full * 18f / 108f); // 每侧 18dp 的被遮罩区域
            Rect src = new Rect(inset, inset, full - inset, full - inset);
            Rect dst = new Rect(0, 0, size, size);
            Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
            canvas.drawBitmap(layers, src, dst, paint);
            layers.recycle();
        } else {
            // 传统位图 / Vector 图标：保持宽高比居中，铺满目标画布。
            int iw = drawable.getIntrinsicWidth();
            int ih = drawable.getIntrinsicHeight();
            int left = 0, top = 0, right = size, bottom = size;
            if (iw > 0 && ih > 0) {
                float scale = Math.min((float) size / iw, (float) size / ih);
                int w = Math.max(1, Math.round(iw * scale));
                int h = Math.max(1, Math.round(ih * scale));
                left = (size - w) / 2;
                top = (size - h) / 2;
                right = left + w;
                bottom = top + h;
            }
            drawable.setBounds(left, top, right, bottom);
            drawable.draw(canvas);
        }
        return out;
    }

    private static void clipToShape(Canvas canvas, int size, String shape) {
        if (SHAPE_SQUARE.equals(shape)) {
            return;
        }
        Path path = new Path();
        if (SHAPE_CIRCLE.equals(shape)) {
            path.addCircle(size / 2f, size / 2f, size / 2f, Path.Direction.CW);
        } else {
            // 圆角方形，圆角约 22.37%（接近 Android 自适应图标的圆角观感）。
            float radius = size * 0.2237f;
            path.addRoundRect(new RectF(0, 0, size, size), radius, radius, Path.Direction.CW);
        }
        canvas.clipPath(path);
    }

    // ------------------------------------------------------------------ 状态/写文件

    private static void writeStatus(File statusFile, String runId, String state, int total, int processed, int exported,
                                    int failed, int size, String shape, boolean includeSystem,
                                    String message, Long elapsedMs) {
        StringBuilder sb = new StringBuilder();
        sb.append("{\n");
        sb.append("  \"state\": ").append(quote(state)).append(",\n");
        sb.append("  \"done\": ").append("done".equals(state) || "error".equals(state)).append(",\n");
        sb.append("  \"runId\": ").append(quote(runId)).append(",\n");
        sb.append("  \"processed\": ").append(processed).append(",\n");
        sb.append("  \"total\": ").append(total).append(",\n");
        sb.append("  \"exported\": ").append(exported).append(",\n");
        sb.append("  \"failed\": ").append(failed).append(",\n");
        sb.append("  \"size\": ").append(size).append(",\n");
        sb.append("  \"shape\": ").append(quote(shape)).append(",\n");
        sb.append("  \"includeSystem\": ").append(includeSystem);
        if (elapsedMs != null) {
            sb.append(",\n  \"elapsedMs\": ").append(elapsedMs).append("\n");
        } else {
            sb.append("\n");
        }
        sb.append("}\n");
        try {
            writeTextAtomic(statusFile, sb.toString());
        } catch (IOException ignored) {
            // 进度文件写失败不中断图标导出；最终由 PC 端轮询超时报告。
        }
    }

    private static void writeTextAtomic(File target, String text) throws IOException {
        File tmp = new File(target.getParentFile(), target.getName() + ".tmp");
        FileOutputStream fos = new FileOutputStream(tmp);
        try {
            Writer writer = new OutputStreamWriter(fos, StandardCharsets.UTF_8);
            writer.write(text);
            writer.flush();
        } finally {
            fos.close();
        }
        if (!tmp.renameTo(target)) {
            // 某些文件系统不允许 rename 覆盖：退化为删除后重命名。
            //noinspection ResultOfMethodCallIgnored
            target.delete();
            if (!tmp.renameTo(target)) {
                throw new IOException("无法写入 " + target.getName());
            }
        }
    }

    private static void deleteRecursively(File file) {
        if (!file.exists()) {
            return;
        }
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) {
                for (File child : children) {
                    deleteRecursively(child);
                }
            }
        }
        //noinspection ResultOfMethodCallIgnored
        file.delete();
    }

    // ------------------------------------------------------------------ 工具

    /** 包名只会包含安全字符，但仍在用作文件名前做一次白名单过滤。 */
    private static String safeFilePart(String pkg) {
        StringBuilder sb = new StringBuilder(pkg.length());
        for (int i = 0; i < pkg.length(); i++) {
            char c = pkg.charAt(i);
            boolean ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
                    || c == '.' || c == '_' || c == '-';
            sb.append(ok ? c : '_');
        }
        return sb.toString();
    }

    private static String csvField(String value) {
        String v = value == null ? "" : value;
        // 防止表格软件把第三方应用名当公式执行。
        char first = v.isEmpty() ? '\0' : v.charAt(0);
        if (first == '=' || first == '+' || first == '-' || first == '@' || first == '\t' || first == '\r') {
            v = "'" + v;
        }
        return "\"" + v.replace("\"", "\"\"") + "\"";
    }

    private static String normalizeShape(String value) {
        if (SHAPE_CIRCLE.equals(value) || SHAPE_SQUARE.equals(value) || SHAPE_SQUIRCLE.equals(value)) {
            return value;
        }
        return SHAPE_SQUIRCLE;
    }

    private static int clamp(int value, int min, int max) {
        return Math.max(min, Math.min(max, value));
    }

    /** 生成 JSON 字符串字面量（含引号）。 */
    private static String quote(String value) {
        if (value == null) {
            return "null";
        }
        StringBuilder sb = new StringBuilder(value.length() + 2);
        sb.append('"');
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            switch (c) {
                case '"':
                    sb.append("\\\"");
                    break;
                case '\\':
                    sb.append("\\\\");
                    break;
                case '\b':
                    sb.append("\\b");
                    break;
                case '\f':
                    sb.append("\\f");
                    break;
                case '\n':
                    sb.append("\\n");
                    break;
                case '\r':
                    sb.append("\\r");
                    break;
                case '\t':
                    sb.append("\\t");
                    break;
                default:
                    if (c < 0x20) {
                        sb.append(String.format(Locale.US, "\\u%04x", (int) c));
                    } else {
                        sb.append(c);
                    }
            }
        }
        sb.append('"');
        return sb.toString();
    }

    private static final class AppRow {
        final ApplicationInfo info;
        final String label;
        final boolean system;

        AppRow(ApplicationInfo info, String label, boolean system) {
            this.info = info;
            this.label = label;
            this.system = system;
        }
    }

    private static final class ExportResult {
        final int exported;
        final int failedCount;

        ExportResult(int exported, int failedCount) {
            this.exported = exported;
            this.failedCount = failedCount;
        }
    }
}
