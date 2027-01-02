/// The tables have the names of those on Android, with the parts that the iPhone app uses.
enum Schema {
    static let migrations = ["""
    CREATE TABLE manga(
        id INTEGER NOT NULL PRIMARY KEY,
        source_id INTEGER NOT NULL,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        author TEXT,
        artist TEXT,
        description TEXT,
        genres TEXT NOT NULL DEFAULT '[]',
        status INTEGER NOT NULL DEFAULT 0,
        cover TEXT,
        link TEXT,
        favorite_at INTEGER,
        notes TEXT NOT NULL DEFAULT '',
        content_type INTEGER NOT NULL DEFAULT 0,
        chapter_flags INTEGER NOT NULL DEFAULT 0,
        reader_flags INTEGER NOT NULL DEFAULT 0,
        initialized INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER,
        page_count INTEGER,
        half_stars INTEGER,
        UNIQUE(source_id, url)
    );
    CREATE TABLE chapter(
        id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER NOT NULL REFERENCES manga(id) ON DELETE CASCADE,
        url TEXT NOT NULL,
        name TEXT NOT NULL,
        scanlator TEXT,
        number REAL,
        date_upload INTEGER,
        source_order INTEGER NOT NULL DEFAULT 0,
        link TEXT,
        read INTEGER NOT NULL DEFAULT 0,
        bookmark INTEGER NOT NULL DEFAULT 0,
        last_page_read INTEGER NOT NULL DEFAULT 0,
        date_fetch INTEGER NOT NULL DEFAULT 0,
        downloaded INTEGER NOT NULL DEFAULT 0,
        UNIQUE(manga_id, url)
    );
    CREATE INDEX chapter_fetched ON chapter(date_fetch);
    CREATE TABLE history(
        chapter_id INTEGER NOT NULL PRIMARY KEY REFERENCES chapter(id) ON DELETE CASCADE,
        manga_id INTEGER NOT NULL REFERENCES manga(id) ON DELETE CASCADE,
        read_at INTEGER NOT NULL,
        read_duration INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX history_manga ON history(manga_id);
    CREATE TABLE reading_session(
        id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER REFERENCES manga(id) ON DELETE CASCADE,
        read_at INTEGER NOT NULL,
        duration INTEGER NOT NULL
    );
    CREATE TABLE category(
        id INTEGER NOT NULL PRIMARY KEY,
        name TEXT NOT NULL UNIQUE,
        position INTEGER NOT NULL
    );
    CREATE TABLE manga_category(
        manga_id INTEGER NOT NULL REFERENCES manga(id) ON DELETE CASCADE,
        category_id INTEGER NOT NULL REFERENCES category(id) ON DELETE CASCADE,
        PRIMARY KEY(manga_id, category_id)
    );
    CREATE TABLE manga_track(
        id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER NOT NULL REFERENCES manga(id) ON DELETE CASCADE,
        tracker_id INTEGER NOT NULL,
        remote_id INTEGER NOT NULL,
        remote_url TEXT NOT NULL,
        library_id INTEGER,
        title TEXT NOT NULL,
        last_chapter_read REAL NOT NULL,
        total_chapters INTEGER NOT NULL,
        status INTEGER NOT NULL,
        score REAL NOT NULL,
        start_date INTEGER,
        finish_date INTEGER,
        private INTEGER NOT NULL DEFAULT 0,
        UNIQUE(manga_id, tracker_id)
    );
    CREATE TABLE highlight(
        id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER NOT NULL REFERENCES manga(id) ON DELETE CASCADE,
        chapter_id INTEGER NOT NULL REFERENCES chapter(id) ON DELETE CASCADE,
        section INTEGER,
        start_offset INTEGER,
        end_offset INTEGER,
        progress INTEGER NOT NULL DEFAULT 0,
        quote TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        color INTEGER NOT NULL DEFAULT 0,
        place TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
    );
    """]
}
