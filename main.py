from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
from typing import List, Optional
import ollama
from rag_core import CareRAG
import logging
import json

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

app = FastAPI(title="Care RAG + Insights System")
rag = CareRAG()

class RebuildRequest(BaseModel):
    patient_id: str
    days: Optional[int] = 90

class AskRequest(BaseModel):
    patient_id: str
    query: str
    event_type: Optional[str] = None
    top_k: Optional[int] = 5

class Source(BaseModel):
    event_id: str
    timestamp: str
    event_type: str
    similarity: float

class AskResponse(BaseModel):
    interpretation: str
    evidence: List[str]
    conditions: str
    confidence: str
    reasoning: str
    suggested_action: str
    validation_request: str
    sources: List[Source]

@app.get("/health")
def health_check():
    return {"status": "ok", "embeddings_count": rag.collection.count()}

@app.post("/ai/rebuild-embeddings")
def rebuild_embeddings(req: RebuildRequest):
    try:
        count = rag.rebuild_embeddings(req.patient_id, req.days)
        return {"status": "success", "embedded_count": count}
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    except Exception as e:
        logger.error(f"Rebuild failed: {e}")
        raise HTTPException(status_code=500, detail="Internal server error during rebuild")

@app.post("/ai/ask", response_model=AskResponse)
def ask(req: AskRequest):
    sources = rag.retrieve(req.patient_id, req.query, req.event_type, req.top_k)
    
    if not sources:
        return {
            "interpretation": "I could not find any relevant historical events to answer your query.",
            "evidence": [],
            "conditions": "N/A",
            "confidence": "Low (0.0)",
            "reasoning": "No matching events found in the database for this patient.",
            "suggested_action": "Please check if the patient has recent activity or try a different query.",
            "validation_request": "Does this match your expectations?",
            "sources": []
        }

    # Prepare context for LLM
    context = "\n".join([s['document'] for s in sources])
    
    prompt = f"""
    You are a cautious care assistant. Based ONLY on the following historical care events, answer the user's query.
    Do not hallucinate, do not make clinical claims, and be very cautious.
    
    Context:
    {context}
    
    User Query: {req.query}
    
    Output format:
    Possible interpretation: <text>
    Evidence (event IDs): <list of IDs>
    Conditions where it applies: <text>
    Confidence + reasoning: <Low/Medium/High> (score 0-1) + <reasoning>
    Suggested action: <text>
    Request validation: (confirm / correct / reject)
    """
    
    response = ollama.generate(model="qwen2.5:3b-instruct", prompt=prompt)
    text = response['response']
    
    # Simple parser for the LLM output
    lines = text.split('\n')
    result = {
        "interpretation": "",
        "evidence": [],
        "conditions": "",
        "confidence": "",
        "reasoning": "",
        "suggested_action": "",
        "validation_request": "Request validation (confirm / correct / reject)",
        "sources": [
            Source(
                event_id=s['metadata']['event_id'],
                timestamp=s['metadata']['occurred_at'],
                event_type=s['metadata']['event_type'],
                similarity=float(s['similarity'])
            ) for s in sources
        ]
    }
    
    current_key = None
    for line in lines:
        if line.startswith("Possible interpretation:"):
            result["interpretation"] = line.replace("Possible interpretation:", "").strip()
            current_key = "interpretation"
        elif line.startswith("Evidence (event IDs):"):
            ids_text = line.replace("Evidence (event IDs):", "").strip()
            result["evidence"] = [i.strip() for i in ids_text.split(',') if i.strip()]
            current_key = "evidence"
        elif line.startswith("Conditions where it applies:"):
            result["conditions"] = line.replace("Conditions where it applies:", "").strip()
            current_key = "conditions"
        elif line.startswith("Confidence + reasoning:"):
            result["confidence"] = line.replace("Confidence + reasoning:", "").strip()
            current_key = "confidence"
        elif line.startswith("Suggested action:"):
            result["suggested_action"] = line.replace("Suggested action:", "").strip()
            current_key = "suggested_action"
        elif line.startswith("Request validation:"):
            result["validation_request"] = line.replace("Request validation:", "").strip()
            current_key = "validation_request"
        elif current_key and line.strip() and ":" not in line[:30]:
            if current_key == "evidence":
                result["evidence"].append(line.strip())
            else:
                result[current_key] += " " + line.strip()

    # Split confidence and reasoning if possible
    if " + " in result["confidence"]:
        parts = result["confidence"].split(" + ", 1)
        result["confidence"] = parts[0]
        result["reasoning"] = parts[1]
    else:
        result["reasoning"] = result["confidence"]

    return result

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
