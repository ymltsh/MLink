package top.wgen.mlink.agent;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.os.Looper;
import android.os.Process;
import android.os.UserHandle;
import android.util.Base64;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.PrintStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.security.MessageDigest;
import java.util.List;
import java.util.Locale;

/** 单次只读请求，stdout 为有序 NDJSON；不启动服务、端口或任意命令。 */
public final class Main {
    static final int PROTOCOL = 1;
    static final String VERSION = "1.0.0";
    private final PrintStream output;
    private final String id;
    private int sequence;
    private int count;
    private Main(String id, PrintStream output) { this.id = id; this.output = output; }

    private void send(String type, JSONObject payload) throws Exception {
        JSONObject frame = new JSONObject().put("protocol", PROTOCOL).put("id", id)
                .put("seq", sequence++).put("type", type).put("data", payload);
        output.println(frame.toString());
        output.flush();
        if (output.checkError()) throw new java.io.EOFException("ADB 通道已关闭");
    }

    private static JSONObject error(String code, Throwable error) throws Exception {
        Throwable cause = error;
        while (cause.getCause() != null && cause != cause.getCause()) cause = cause.getCause();
        return new JSONObject().put("code", code).put("message", cause.getClass().getSimpleName())
                .put("retryable", !(cause instanceof SecurityException));
    }

    public static void main(String[] args) {
        PrintStream wire = System.out;
        // ROM/framework 诊断不得混入协议输出。
        System.setOut(System.err);
        Main agent = new Main("invalid", wire);
        Thread watchdog = null;
        int exit = 0;
        try {
            if (args.length != 1 || args[0].length() > 24000 || !args[0].matches("[A-Za-z0-9_-]+"))
                throw new IllegalArgumentException("请求编码无效");
            JSONObject request = new JSONObject(new String(Base64.decode(args[0], Base64.URL_SAFE | Base64.NO_WRAP), "UTF-8"));
            String id = request.getString("id");
            if (!id.matches("[a-zA-Z0-9_-]{1,64}")) throw new IllegalArgumentException("请求 ID 无效");
            agent = new Main(id, wire);
            int timeout = request.getInt("timeoutMs");
            if (timeout < 1000 || timeout > 120000) throw new IllegalArgumentException("超时无效");
            // 即使 Binder/厂商资源实现卡死，连接取消后也不会留下无限期进程。
            watchdog = new Thread(() -> {
                try { Thread.sleep(timeout); Process.killProcess(Process.myPid()); }
                catch (InterruptedException ignored) { }
            }, "mlink-agent-deadline");
            watchdog.setDaemon(true);
            watchdog.start();
            final String requestId = id;
            Thread cancelReader = new Thread(() -> {
                try {
                    // 控制消息只有当前请求的取消；EOF 表示控制端已离开。
                    String line = new java.io.BufferedReader(new java.io.InputStreamReader(System.in, java.nio.charset.StandardCharsets.UTF_8)).readLine();
                    if (line == null || line.equals("cancel:" + requestId)) Process.killProcess(Process.myPid());
                } catch (java.io.IOException ignored) { Process.killProcess(Process.myPid()); }
            }, "mlink-agent-cancel");
            cancelReader.setDaemon(true);
            cancelReader.start();
            if (Process.myUid() != 2000) throw new SecurityException("Agent 必须以 shell 身份运行");
            if (request.getInt("protocol") != PROTOCOL) throw new IllegalArgumentException("协议版本不兼容");
            String digest = ownDigest();
            if (!digest.equals(request.getString("sha256"))) throw new SecurityException("Agent 摘要不一致");
            agent.send("hello", new JSONObject().put("version", VERSION).put("sha256", digest)
                    .put("sdk", Build.VERSION.SDK_INT).put("uid", Process.myUid()));
            String op = request.getString("op");
            if (!op.equals("info")) {
                int user = request.getInt("user");
                if (user < 0) throw new IllegalArgumentException("用户无效");
                Context context = context(user, request.optString("locale", ""));
                if (op.equals("list")) agent.list(context, user);
                else if (op.equals("icons")) agent.icons(context, request.getJSONArray("packages"), request.getInt("size"));
                else throw new IllegalArgumentException("不支持的只读操作");
            }
            agent.send("done", new JSONObject().put("count", agent.count));
        } catch (Throwable failure) {
            exit = 1;
            try { agent.send("error", error(failure instanceof SecurityException ? "PERMISSION" : "REQUEST_FAILED", failure)); }
            catch (Throwable ignored) { }
        } finally {
            if (watchdog != null) watchdog.interrupt();
            wire.flush();
        }
        System.exit(exit);
    }

    private static String ownDigest() throws Exception {
        // 只允许固定部署路径，不接受控制端传入文件路径。
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        try (FileInputStream input = new FileInputStream("/data/local/tmp/mlink-agent.apk")) {
            byte[] bytes = new byte[32768];
            for (int n; (n = input.read(bytes)) != -1;) digest.update(bytes, 0, n);
        }
        StringBuilder hex = new StringBuilder();
        for (byte b : digest.digest()) hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        return hex.toString();
    }

    private static Context context(int user, String locale) throws Exception {
        if (Looper.getMainLooper() == null) Looper.prepareMainLooper();
        Class<?> thread = Class.forName("android.app.ActivityThread");
        Object activityThread = thread.getMethod("systemMain").invoke(null);
        Context system = (Context) thread.getMethod("getSystemContext").invoke(activityThread);
        java.lang.reflect.Constructor<UserHandle> userConstructor = UserHandle.class.getDeclaredConstructor(int.class);
        userConstructor.setAccessible(true);
        UserHandle handle = userConstructor.newInstance(user);
        Method create = Context.class.getMethod("createPackageContextAsUser", String.class, int.class, UserHandle.class);
        Context shell = (Context) create.invoke(system, "com.android.shell", 0, handle);
        // 从系统服务拿当前配置，不能沿用 app_process 默认英文配置。
        Class<?> am = Class.forName("android.app.ActivityManager");
        Object service;
        if (Build.VERSION.SDK_INT >= 26) service = am.getMethod("getService").invoke(null);
        else service = Class.forName("android.app.ActivityManagerNative").getMethod("getDefault").invoke(null);
        Method configMethod = Class.forName("android.app.IActivityManager").getMethod("getConfiguration");
        Configuration config = new Configuration((Configuration) configMethod.invoke(service));
        if (!locale.isEmpty()) {
            if (locale.length() > 64 || !locale.matches("[a-zA-Z0-9-]+")) throw new IllegalArgumentException("语言无效");
            config.setLocale(Locale.forLanguageTag(locale));
        }
        return shell.createConfigurationContext(config);
    }

    // GET_* 是 API 23 上与 MATCH_* 相同的位值；Direct Boot 位仅在 24+ 使用。
    private static final int FLAGS = PackageManager.GET_UNINSTALLED_PACKAGES
            | PackageManager.GET_DISABLED_COMPONENTS
            | (Build.VERSION.SDK_INT >= 24 ? 0x00080000 | 0x00040000 : 0);

    private void list(Context context, int user) throws Exception {
        PackageManager pm = context.getPackageManager();
        // PackageManager 的 ParceledListSlice 自动分页 Binder 结果，不限制应用数。
        List<PackageInfo> packages = pm.getInstalledPackages(FLAGS);
        JSONArray batch = new JSONArray();
        Field privateFlags = ApplicationInfo.class.getField("privateFlags");
        for (PackageInfo info : packages) {
            ApplicationInfo app = info.applicationInfo;
            if (app == null || (app.flags & ApplicationInfo.FLAG_INSTALLED) == 0) continue;
            JSONObject row = new JSONObject().put("package", info.packageName).put("user", user);
            try {
                boolean hidden = (privateFlags.getInt(app) & 1) != 0; // AOSP PRIVATE_FLAG_HIDDEN
                row.put("enabled", app.enabled).put("hidden", hidden)
                        .put("system", (app.flags & (ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) != 0)
                        .put("version", info.versionName).put("code", Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode)
                        .put("installed", info.firstInstallTime).put("updated", info.lastUpdateTime)
                        .put("path", app.sourceDir).put("splits", new JSONArray(app.splitSourceDirs == null ? new String[0] : app.splitSourceDirs));
                try {
                    Resources resources = pm.getResourcesForApplication(app);
                    CharSequence label = app.nonLocalizedLabel != null ? app.nonLocalizedLabel
                            : app.labelRes != 0 ? resources.getText(app.labelRes) : info.packageName;
                    row.put("label", label.toString().substring(0, Math.min(4096, label.length())));
                } catch (Throwable failure) {
                    row.put("label", info.packageName).put("resourceError", error("LABEL_RESOURCE", failure));
                }
            } catch (Throwable failure) {
                row.put("resourceError", error("PACKAGE_RESOURCE", failure));
            }
            batch.put(row);
            count++;
            if (batch.length() == 32) { send("apps", new JSONObject().put("items", batch)); batch = new JSONArray(); }
        }
        if (batch.length() != 0) send("apps", new JSONObject().put("items", batch));
    }

    private void icons(Context context, JSONArray names, int size) throws Exception {
        if (names.length() < 1 || names.length() > 48 || size < 24 || size > 192)
            throw new IllegalArgumentException("图标批次或尺寸无效");
        PackageManager pm = context.getPackageManager();
        for (int i = 0; i < names.length(); ++i) {
            String name = names.getString(i);
            if (!name.matches("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)*")) throw new IllegalArgumentException("包名无效");
            JSONObject row = new JSONObject().put("package", name);
            Bitmap bitmap = null;
            try {
                ApplicationInfo app = pm.getApplicationInfo(name, FLAGS);
                Resources resources = pm.getResourcesForApplication(app);
                // Android Resources 负责 split/配置选择，Drawable 负责 adaptive/vector 层合成和遮罩。
                Drawable drawable = app.icon == 0 ? pm.getDefaultActivityIcon() : resources.getDrawable(app.icon, null);
                bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
                drawable.setBounds(0, 0, size, size);
                drawable.draw(new Canvas(bitmap));
                ByteArrayOutputStream png = new ByteArrayOutputStream();
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, png) || png.size() > 196608)
                    throw new IllegalStateException("图标过大");
                row.put("png", Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP));
            } catch (Throwable failure) { row.put("error", error("ICON_RESOURCE", failure)); }
            finally { if (bitmap != null) bitmap.recycle(); }
            send("icon", row);
            count++;
        }
    }
}
