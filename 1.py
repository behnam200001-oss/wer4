import os

# Configuration
OUTPUT_FILE = "combined_output.txt"
FILE_EXTENSIONS = ['.cu', '.h', '.cpp', '.c', '.hpp', '.cc', '.cxx', 
                   '.hxx', '.txt', '.py', '.sh', '.md', '.json', 
                   '.xml', '.yaml', '.yml', '.ini', '.cfg', '.conf', 
                   '.log', '.csv', '.tsv', '.html', '.htm', '.css', '.js']

def main():
    root_dir = '.'  # Current directory (script location)
    output_path = os.path.join(root_dir, OUTPUT_FILE)
    
    # Get absolute path of output file to exclude it from processing
    output_abs_path = os.path.abspath(output_path)
    
    with open(output_path, 'w', encoding='utf-8') as outfile:
        # Walk through all directories and files
        for dirpath, _, filenames in os.walk(root_dir):
            for filename in filenames:
                file_path = os.path.join(dirpath, filename)
                file_abs_path = os.path.abspath(file_path)
                
                # Skip the output file itself
                if file_abs_path == output_abs_path:
                    continue
                
                # Check file extension
                if any(filename.lower().endswith(ext) for ext in FILE_EXTENSIONS):
                    # Calculate relative path from root
                    rel_path = os.path.relpath(file_path, root_dir)
                    dir_name = os.path.dirname(rel_path)
                    file_name = os.path.basename(rel_path)
                    
                    # Write file header
                    outfile.write(f"Path: {dir_name if dir_name else '.'}\n")
                    outfile.write(f"Filename: {file_name}\n")
                    outfile.write("=" * 70 + "\n")
                    
                    # Read and write file content
                    try:
                        with open(file_path, 'r', encoding='utf-8') as infile:
                            content = infile.read()
                            outfile.write(content)
                    except UnicodeDecodeError:
                        # Fallback encoding for non-UTF-8 files
                        try:
                            with open(file_path, 'r', encoding='latin-1') as infile:
                                content = infile.read()
                                outfile.write(content)
                        except Exception as e:
                            outfile.write(f"Error reading file: {str(e)}\n")
                    except Exception as e:
                        outfile.write(f"Error reading file: {str(e)}\n")
                    
                    # File separator
                    outfile.write("\n" + "=" * 70 + "\n" * 3)

    print(f"Combined output created: {os.path.abspath(output_path)}")

if __name__ == "__main__":
    main()