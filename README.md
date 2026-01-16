# Care RAG + Insights System (Phase-1)

This system provides a lean RAG (Retrieval-Augmented Generation) and insights engine for carers and professionals, using the production database schema as the authoritative source.

## Components
- **FastAPI Backend**: Provides endpoints for rebuilding embeddings and querying the assistant.
- **RAG Core**: Handles vector storage (ChromaDB) and retrieval with patient-scoping.
- **Hourly Insights**: A background job that reviews recent events and generates proactive insights.
- **Ollama**: Local LLM (Qwen2.5-3B) and Embeddings (nomic-embed-text).

## Setup & Run

### 1. Initialize Database
```bash
python3 init_db_v2.py
```

### 2. Start Backend
```bash
python3 main.py
```
The service will run on `http://localhost:8000`.

### 3. Run Hourly Insights
```bash
python3 hourly_insights.py
```

## API Endpoints

### Health Check
`GET /health`
Confirms the service is up and shows the number of embedded events.

### Rebuild Embeddings
`POST /ai/rebuild-embeddings`
Rebuilds the vector corpus for a specific patient.
```json
{
  "patient_id": "00000000-0000-0000-0000-000000000001",
  "days": 90
}
```

### Ask Assistant
`POST /ai/ask`
Retrieves historical context and generates a cautious interpretation.
```json
{
  "patient_id": "00000000-0000-0000-0000-000000000001",
  "query": "What does the patient usually want when they select water?",
  "top_k": 3
}
```

## Example Request (cURL)
```bash
curl -X POST http://localhost:8000/ai/ask \
     -H "Content-Type: application/json" \
     -d '{"patient_id": "00000000-0000-0000-0000-000000000001", "query": "Is there a pattern in food selection?"}'
```

## Design Principles
- **Strict Schema**: Only uses tables defined in `001_schema.sql`.
- **Patient Scoped**: All retrieval is strictly filtered by `patient_id`.
- **Explainable**: Every response includes source event IDs and similarity scores.
- **Cautious**: LLM is prompted to avoid clinical claims and provide interpretations only.
