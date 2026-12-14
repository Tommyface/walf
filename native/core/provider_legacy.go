package core

import (
	"encoding/json"
)

type Tab struct {
	ID   string
	Name string
}

type legacyTabList []Tab


type apiEnvelope struct {
	Code json.RawMessage `json:"code"`
	Msg  string          `json:"msg"`
	Hash json.RawMessage `json:"hash"`
	Data json.RawMessage `json:"data"`
}


type listResponse struct {
	List []Drama `json:"list"`
}

type detailResponse struct {
	Drama
	Title    string    `json:"title"`
	Name     string    `json:"name"`
	Chapters []Chapter `json:"chapters"`
}








type legacyAPIError struct{ code, message string }


