package com.traceit.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.SmsMessage
import android.util.Log

class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "android.provider.Telephony.SMS_RECEIVED") return
        val bundle = intent.extras ?: return
        try {
            val pdus = bundle.get("pdus") as Array<*>? ?: return
            for (pdu in pdus) {
                val msg = SmsMessage.createFromPdu(pdu as ByteArray)
                val body = msg.messageBody?.trim()?.uppercase() ?: ""
                Log.d("TRACE_IT_SMS", "From ${msg.originatingAddress}: $body")
            }
        } catch (e: Exception) {
            Log.e("TRACE_IT_SMS", "error", e)
        }
    }
}
