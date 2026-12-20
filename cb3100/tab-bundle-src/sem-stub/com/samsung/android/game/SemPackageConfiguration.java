package com.samsung.android.game;

/**
 * Stub for Samsung's framework SemPackageConfiguration, absent in
 * WayDroid-ATV LineageOS. Surface matches GameOptimizingService
 * references (dexdump-verified 20 Dec 2026): constructor(String),
 * setCategory(int), setCategoryByUser(int),
 * setDynamicSurfaceScaling(float), setPerformancePolicyForSsrm(String).
 * Values are stored locally only; nothing is applied to any real
 * game service.
 */
public class SemPackageConfiguration {
    private final String packageName;
    private int category;
    private int categoryByUser;
    private float dynamicSurfaceScaling;
    private String performancePolicyForSsrm;

    public SemPackageConfiguration(String packageName) {
        this.packageName = packageName;
    }

    public String getPackageName() {
        return packageName;
    }

    public void setCategory(int category) {
        this.category = category;
    }

    public int getCategory() {
        return category;
    }

    public void setCategoryByUser(int categoryByUser) {
        this.categoryByUser = categoryByUser;
    }

    public int getCategoryByUser() {
        return categoryByUser;
    }

    public void setDynamicSurfaceScaling(float scale) {
        this.dynamicSurfaceScaling = scale;
    }

    public float getDynamicSurfaceScaling() {
        return dynamicSurfaceScaling;
    }

    public void setPerformancePolicyForSsrm(String policy) {
        this.performancePolicyForSsrm = policy;
    }

    public String getPerformancePolicyForSsrm() {
        return performancePolicyForSsrm;
    }

    @Override
    public String toString() {
        return "SemPackageConfiguration{packageName=" + packageName
                + ", category=" + category
                + ", categoryByUser=" + categoryByUser
                + ", dynamicSurfaceScaling=" + dynamicSurfaceScaling
                + ", performancePolicyForSsrm=" + performancePolicyForSsrm + "}";
    }
}
