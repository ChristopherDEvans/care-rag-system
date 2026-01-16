import sqlite3
import json
from datetime import datetime, timedelta
import uuid

def init_db():
    conn = sqlite3.connect('care_system.db')
    cursor = conn.cursor()

    # Create only the necessary tables for Phase-1
    cursor.execute("""
    CREATE TABLE IF NOT EXISTS patients (
        id TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        created_at DATETIME DEFAULT CURRENT_TIMESTAMP
    )""")

    cursor.execute("""
    CREATE TABLE IF NOT EXISTS events (
        id TEXT PRIMARY KEY,
        patient_id TEXT NOT NULL,
        occurred_at DATETIME NOT NULL,
        event_type TEXT NOT NULL,
        actor_type TEXT NOT NULL,
        payload TEXT NOT NULL DEFAULT '{}',
        FOREIGN KEY (patient_id) REFERENCES patients(id)
    )""")

    cursor.execute("""
    CREATE TABLE IF NOT EXISTS model_suggestions (
        id TEXT PRIMARY KEY,
        patient_id TEXT NOT NULL,
        created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
        model_version TEXT NOT NULL,
        input_event_ids TEXT NOT NULL,
        suggestions TEXT NOT NULL,
        FOREIGN KEY (patient_id) REFERENCES patients(id)
    )""")

    # Seed data
    patient_id = "00000000-0000-0000-0000-000000000001"
    cursor.execute("INSERT OR IGNORE INTO patients (id, display_name) VALUES (?, ?)", (patient_id, "John Doe"))
    
    events = [
        ("pecs.selection", {"item": "water", "mood": "thirsty"}),
        ("pecs.selection", {"item": "apple", "mood": "hungry"}),
        ("app.foreground_changed", {"app": "communication_board"}),
        ("pecs.selection", {"item": "sleep", "mood": "tired"}),
        ("pecs.selection", {"item": "toilet", "mood": "urgent"}),
    ]
    
    now = datetime.now()
    for i, (etype, payload) in enumerate(events):
        event_id = str(uuid.uuid4())
        occurred_at = (now - timedelta(hours=i)).isoformat()
        cursor.execute(
            "INSERT OR IGNORE INTO events (id, patient_id, occurred_at, event_type, actor_type, payload) VALUES (?, ?, ?, ?, ?, ?)",
            (event_id, patient_id, occurred_at, etype, "child", json.dumps(payload))
        )
    
    conn.commit()
    print(f"Database initialized with patient_id: {patient_id}")
    conn.close()
    return patient_id

if __name__ == "__main__":
    init_db()
