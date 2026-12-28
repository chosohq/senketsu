package contract

import "testing"

func TestObjectMetadataGrammar(t *testing.T) {
	for _, key := range []string{"a-b_c9", "0", "a-", "k_", "1_2--3"} {
		if !(ObjectHeaders{Metadata: map[string]string{key: "x y"}}).Valid() {
			t.Errorf("rejected portable key %q", key)
		}
	}
	for _, key := range []string{"Owner", "_x", "-x", "", "a.b", "a/b", "é"} {
		if (ObjectHeaders{Metadata: map[string]string{key: "x"}}).Valid() {
			t.Errorf("accepted invalid key %q", key)
		}
	}
}
