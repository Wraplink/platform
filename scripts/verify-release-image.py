"""Check one platform, one image. Only emit content identifiers."""
import hashlib
import json
import re
import sys
import tarfile


def sha(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


def check(label, actual, allowed):
    if actual not in allowed:
        raise ValueError(f"{label}: got {actual}, expected one of {sorted(allowed)}")


def verify(path, metadata, local):
    exporter = metadata["containerimage.digest"]
    reported = metadata.get("containerimage.config.digest")
    for value in (local, exporter, reported or local):
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", value):
            raise ValueError("Malformed image metadata digest")
    with open(path, "rb") as stream:
        archive = hashlib.file_digest(stream, "sha256").hexdigest()
    print(f"local_id={local} exporter={exporter} reported_config={reported} archive_sha256={archive} registry_manifest=unpublished", flush=True)
    with tarfile.open(path) as image:
        def read(name):
            return image.extractfile(name).read()

        entry, = json.loads(read("manifest.json"))
        config = sha(read(entry["Config"]))
        print("saved_config=" + config, flush=True)
        if reported is not None:
            check("BuildKit config vs saved config", reported, {config})
        verified = {config}

        def walk(desc):
            ref = desc["digest"]
            data = read("blobs/" + ref.replace(":", "/"))
            check("OCI descriptor hash", sha(data), {ref})
            check("OCI descriptor length", len(data), {desc["size"]})
            obj = json.loads(data)
            if "config" in obj:
                print("oci_manifest=" + ref, flush=True)
                check("manifest config vs saved config", obj["config"]["digest"], {config})
                for layer in obj["layers"]:
                    digest = layer["digest"]
                    with image.extractfile("blobs/" + digest.replace(":", "/")) as f:
                        actual = "sha256:" + hashlib.file_digest(f, "sha256").hexdigest()
                    check("layer content hash", actual, {digest})
            else:
                print("oci_index=" + ref, flush=True)
                child, = obj["manifests"]
                walk(child)
            verified.add(ref)

        if "index.json" in image.getnames():
            index = read("index.json")
            print("archive_index=" + sha(index), flush=True)
            root, = json.loads(index)["manifests"]
            walk(root)
            verified.add(sha(index))
        check("Docker local ID vs verified archive", local, verified)
        # A classic store may reserialize the manifest on load. In that case
        # bind the original exporter descriptor to the independently checked config.
        if exporter not in verified:
            descriptor = metadata.get("containerimage.descriptor", {})
            check("exporter vs BuildKit descriptor", exporter, {descriptor.get("digest")})
            check("exporter config vs saved bytes", reported, {config})
            print("exporter descriptor verified through BuildKit config; manifest bytes differ")


if __name__ == "__main__":
    with open(sys.argv[2]) as source:
        verify(sys.argv[1], json.load(source), sys.argv[3])
