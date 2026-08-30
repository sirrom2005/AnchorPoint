package com.rohanmorris.anchorpoint;

import android.app.Application;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.os.Build;

/**
 * Creates the mesh foreground-service notification channel before any
 * {@code startForegroundService()} call. On Android 8 (Nexus 6P) the system
 * kills the app if that service does not reach {@code startForeground()} with
 * a notification posted to an existing channel.
 */
public class AnchorPointApplication extends Application {
    public static final String MESH_NOTIFICATION_CHANNEL_ID = "anchorpoint_mesh";

    @Override
    public void onCreate() {
        super.onCreate();
        createMeshNotificationChannel();
    }

    private void createMeshNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return;
        }

        NotificationChannel channel = new NotificationChannel(
                MESH_NOTIFICATION_CHANNEL_ID,
                "AnchorPoint mesh",
                NotificationManager.IMPORTANCE_LOW
        );
        channel.setDescription("Keeps AnchorPoint ready while the app is in the background.");
        channel.setShowBadge(false);
        channel.enableLights(false);
        channel.enableVibration(false);

        NotificationManager manager = getSystemService(NotificationManager.class);
        if (manager != null) {
            manager.createNotificationChannel(channel);
        }
    }
}
