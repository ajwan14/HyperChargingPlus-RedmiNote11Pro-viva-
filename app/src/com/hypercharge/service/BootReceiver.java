package com.hypercharge.service;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        // Notification lifecycle is managed by Magisk service.sh once active,
        // preventing ghost notifications when the module is disabled.
    }
}
