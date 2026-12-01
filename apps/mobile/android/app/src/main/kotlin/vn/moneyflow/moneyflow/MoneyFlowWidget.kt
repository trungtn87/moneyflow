package vn.moneyflow.moneyflow

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

class MoneyFlowWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val views = RemoteViews(context.packageName, R.layout.moneyflow_widget)
        views.setTextViewText(R.id.moneyflow_balance, widgetData.getString("balance", null) ?: "Số dư đang ẩn")
        views.setTextViewText(R.id.moneyflow_flow, widgetData.getString("flow", null) ?: "")
        views.setTextViewText(R.id.moneyflow_due, widgetData.getString("due", null) ?: "")
        for ((button, type) in listOf(R.id.moneyflow_expense to "expense", R.id.moneyflow_income to "income")) {
            val target = Uri.parse("moneyflow://entry?type=$type")
            views.setOnClickPendingIntent(button, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, target))
        }
        views.setOnClickPendingIntent(R.id.moneyflow_balance, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java))
        appWidgetManager.updateAppWidget(appWidgetIds, views)
    }
}
