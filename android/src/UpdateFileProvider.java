package com.acefina.mydeepal.community;

import android.content.*;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

/** Only the locally verified APK can be shared with Android's package installer. */
public final class UpdateFileProvider extends ContentProvider {
    static File file(Context context) { return new File(context.getCacheDir(), "my-deepal-update.apk"); }
    static Uri uri(Context context) { return Uri.parse("content://" + context.getPackageName() + ".update/MyDeepal.apk"); }

    private File checked(Uri requested) {
        if (!uri(getContext()).equals(requested)) throw new IllegalArgumentException("Unknown update file");
        return file(getContext());
    }

    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri requested) {
        checked(requested);
        return "application/vnd.android.package-archive";
    }
    @Override public ParcelFileDescriptor openFile(Uri requested, String mode) throws FileNotFoundException {
        if (!"r".equals(mode)) throw new FileNotFoundException("Read only");
        return ParcelFileDescriptor.open(checked(requested), ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public Cursor query(Uri requested, String[] projection, String selection, String[] args, String sort) {
        File apk = checked(requested);
        String[] columns = projection != null ? projection : new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        MatrixCursor cursor = new MatrixCursor(columns);
        MatrixCursor.RowBuilder row = cursor.newRow();
        for (String column : columns) {
            if (OpenableColumns.DISPLAY_NAME.equals(column)) row.add("MyDeepal.apk");
            else if (OpenableColumns.SIZE.equals(column)) row.add(apk.length());
            else row.add(null);
        }
        return cursor;
    }
    @Override public Uri insert(Uri u, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri u, ContentValues values, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri u, String selection, String[] args) { throw new UnsupportedOperationException(); }
}
