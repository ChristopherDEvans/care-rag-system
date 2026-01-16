import sqlite3
import json
import ollama
from rag_core import CareRAG
from datetime import datetime, timedelta
import uuid
import logging

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

def run_hourly_insights():
    rag = CareRAG()
    conn = rag.get_db_connection()
    cursor = conn.cursor()
    
    # 1. Identify patients with recent activity (last hour)
    one_hour_ago = (datetime.now() - timedelta(hours=1)).isoformat()
    cursor.execute("SELECT DISTINCT patient_id FROM events WHERE occurred_at >= ?", (one_hour_ago,))
    patients = cursor.fetchall()
    
    for p_row in patients:
        patient_id = p_row['patient_id']
        logger.info(f"Generating insights for patient: {patient_id}")
        
        # 2. Get recent events for this patient
        cursor.execute("SELECT * FROM events WHERE patient_id = ? AND occurred_at >= ?", (patient_id, one_hour_ago))
        recent_events = cursor.fetchall()
        
        # 3. For each recent event, retrieve historical context
        for event in recent_events:
            context_events = rag.retrieve(patient_id, event['payload'], top_k=3)
            
            # 4. Generate insight using LLM
            context_text = "\n".join([s['document'] for s in context_events])
            prompt = f"""
            Review the following recent event and historical context for a patient.
            Produce 1-3 explainable insights. Do not make clinical claims.
            
            Recent Event: {event['event_type']} - {event['payload']}
            Historical Context:
            {context_text}
            
            Output format:
            - Insight: <text>
            - Reasoning: <text>
            - Confidence: <0-1>
            """
            
            response = ollama.generate(model="qwen2.5:3b-instruct", prompt=prompt)
            insight_text = response['response']
            
            # 5. Store in model_suggestions (as per schema)
            suggestion_id = str(uuid.uuid4())
            cursor.execute("""
                INSERT INTO model_suggestions (id, patient_id, model_version, input_event_ids, suggestions)
                VALUES (?, ?, ?, ?, ?)
            """, (
                suggestion_id, 
                patient_id, 
                "qwen2.5:3b-instruct", 
                json.dumps([event['id']]), 
                json.dumps([{"insight": insight_text}])
            ))
            logger.info(f"Stored insight for event {event['id']}")
            
    conn.commit()
    conn.close()

if __name__ == "__main__":
    run_hourly_insights()
