import sqlite3
import json
import ollama
import chromadb
from chromadb.config import Settings
from datetime import datetime, timedelta
import logging

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

class CareRAG:
    def __init__(self, db_path='care_system.db', chroma_path='./chroma_db'):
        self.db_path = db_path
        self.chroma_client = chromadb.PersistentClient(path=chroma_path)
        self.collection = self.chroma_client.get_or_create_collection(name="care_events")

    def get_db_connection(self):
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        return conn

    def generate_embedding(self, text):
        response = ollama.embeddings(model="nomic-embed-text", prompt=text)
        return response["embedding"]

    def rebuild_embeddings(self, patient_id, days=90):
        conn = self.get_db_connection()
        cursor = conn.cursor()
        
        since_date = (datetime.now() - timedelta(days=days)).isoformat()
        
        cursor.execute("""
            SELECT id, patient_id, occurred_at, event_type, payload 
            FROM events 
            WHERE patient_id = ? AND occurred_at >= ?
        """, (patient_id, since_date))
        
        rows = cursor.fetchall()
        if not rows:
            raise ValueError(f"No events found for patient {patient_id} in the last {days} days. Rebuild failed.")

        embedded_count = 0
        for row in rows:
            event_id = row['id']
            # Construct document text
            doc_text = f"Event ID: {event_id} | Patient: {row['patient_id']} | Time: {row['occurred_at']} | Type: {row['event_type']} | Data: {row['payload']}"
            
            embedding = self.generate_embedding(doc_text)
            
            self.collection.upsert(
                ids=[event_id],
                embeddings=[embedding],
                metadatas=[{
                    "patient_id": row['patient_id'],
                    "event_type": row['event_type'],
                    "occurred_at": row['occurred_at'],
                    "event_id": event_id
                }],
                documents=[doc_text]
            )
            embedded_count += 1
            
        conn.close()
        logger.info(f"Rebuilt embeddings for patient {patient_id}: {embedded_count} events.")
        return embedded_count

    def retrieve(self, patient_id, query_text, event_type=None, top_k=5):
        query_embedding = self.generate_embedding(query_text)
        
        where_clause = {"patient_id": patient_id}
        if event_type:
            where_clause["event_type"] = event_type
            
        results = self.collection.query(
            query_embeddings=[query_embedding],
            n_results=top_k,
            where=where_clause
        )
        
        formatted_results = []
        if results['ids']:
            for i in range(len(results['ids'][0])):
                formatted_results.append({
                    "event_id": results['ids'][0][i],
                    "similarity": 1 - results['distances'][0][i], # Chroma uses distance, convert to similarity
                    "metadata": results['metadatas'][0][i],
                    "document": results['documents'][0][i]
                })
        
        return formatted_results

if __name__ == "__main__":
    # Quick test
    rag = CareRAG()
    p_id = "00000000-0000-0000-0000-000000000001"
    count = rag.rebuild_embeddings(p_id)
    print(f"Embedded {count} events.")
    
    results = rag.retrieve(p_id, "thirsty or needs water")
    for r in results:
        print(f"Match: {r['event_id']} (Sim: {r['similarity']:.4f}) - {r['document']}")
