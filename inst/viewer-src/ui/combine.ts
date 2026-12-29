// Which snapshots are versions of one object, and which objects are combined
// ones (a giottoMulti's), as the project page lists them (ui/objects.ts).
export interface Version {
  name: string;
  tag: string;
  object?: string | null;       // its object's uid, shared by its versions
  samples?: string[];           // a combined object's samples
}

export const isCombined = (s: Version): boolean => !!s.samples?.length;

// The object a snapshot is a version of; one saved without a uid is its own
export const objectKey = (s: Version): string => s.object || s.tag;
