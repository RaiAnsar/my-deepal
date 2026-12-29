package com.acefina.mydeepal.community;

public final class DashboardThemeTest {
    public static void main(String[] args) {
        assert "signature".equals(DashboardClient.storedTheme("studio"));
        for (String choice : new String[]{"compact", "milky", "signature"}) {
            assert choice.equals(DashboardClient.storedTheme(choice));
        }
        assert "compact".equals(DashboardClient.storedTheme(null));
        assert "compact".equals(DashboardClient.storedTheme("unknown"));
    }
}
